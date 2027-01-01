// Package play is the room server: it lets phones in with a ticket and keeps
// the rooms.
package play

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"

	"github.com/Asif-Faizal/wrong-way/server/api"
	"github.com/Asif-Faizal/wrong-way/server/directory"
	"github.com/Asif-Faizal/wrong-way/server/room"
	"github.com/Asif-Faizal/wrong-way/server/store"
	"github.com/Asif-Faizal/wrong-way/server/ticket"
)

const (
	quiet     = 15 * time.Second // phones ping every few seconds, so silence means gone
	perSecond = 60               // messages one phone may send
	saveTries = 8
)

type open struct {
	*room.Room
	info room.Info
}

type Host struct {
	ID, URL    string
	Dir        directory.Directory
	Key        []byte
	Save       func(context.Context, store.Match) error
	Link       func(code string) string
	TrustProxy bool
	PerAddress int // connections from one address. Mobile networks share them
	Stats      room.Stats

	mu        sync.Mutex
	rooms     map[string]*open
	addresses map[string]int
	draining  bool
	saves     sync.WaitGroup
	unsaved   atomic.Int64
}

func (h *Host) Start(ctx context.Context) error {
	h.rooms, h.addresses = map[string]*open{}, map[string]int{}
	if err := h.report(ctx); err != nil {
		return err
	}
	go func() {
		for range time.Tick(directory.Beat) {
			rctx, done := context.WithTimeout(context.Background(), directory.Beat)
			if err := h.report(rctx); err != nil {
				slog.Error("cannot report to the directory", "err", err)
			}
			done()
		}
	}()
	return nil
}

func (h *Host) report(ctx context.Context) error {
	h.mu.Lock()
	list := make([]directory.Room, 0, len(h.rooms))
	for code, o := range h.rooms {
		list = append(list, directory.Room{Code: code, Server: h.ID, Host: o.info.Host, Full: o.info.Full, People: o.info.People})
	}
	s := directory.Server{ID: h.ID, URL: h.URL, Rooms: len(list), Draining: h.draining}
	h.mu.Unlock()
	return h.Dir.Report(ctx, s, list)
}

// Drain takes no new rooms, waits for the races that are on, and for their
// results to be saved.
func (h *Host) Drain(ctx context.Context) {
	h.mu.Lock()
	h.draining = true
	all := make([]*open, 0, len(h.rooms))
	for _, o := range h.rooms {
		all = append(all, o)
	}
	h.mu.Unlock()
	if err := h.report(ctx); err != nil {
		slog.Error("cannot report to the directory", "err", err)
	}
	for _, o := range all {
		o.Drain()
	}
	for ctx.Err() == nil && h.Stats.Rooms.Load() > 0 {
		time.Sleep(50 * time.Millisecond)
	}
	saved := make(chan struct{})
	go func() { h.saves.Wait(); close(saved) }()
	select {
	case <-saved:
	case <-ctx.Done():
	}
	h.Dir.Leave(context.WithoutCancel(ctx), h.ID)
}

func (h *Host) save(m store.Match) {
	h.saves.Add(1)
	h.unsaved.Add(1)
	go func() {
		defer h.saves.Done()
		defer h.unsaved.Add(-1)
		wait := 200 * time.Millisecond
		for try := 1; ; try++ {
			ctx, done := context.WithTimeout(context.Background(), 10*time.Second)
			err := h.Save(ctx, m)
			done()
			if err == nil {
				return
			}
			slog.Error("a result was not saved", "match", m.ID, "try", try, "err", err)
			if try == saveTries {
				return
			}
			time.Sleep(wait)
			wait *= 2
		}
	}()
}

// room finds the ticket's room, or opens it if the ticket is new.
func (h *Host) room(ctx context.Context, t ticket.Ticket) *open {
	h.mu.Lock()
	o := h.rooms[t.Room]
	h.mu.Unlock()
	if o != nil || !t.Fresh(time.Now()) {
		return o
	}
	if r, ok, err := h.Dir.Find(ctx, t.Room); err != nil || !ok || r.Server != h.ID {
		return nil
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if o := h.rooms[t.Room]; o != nil || h.draining {
		return o
	}
	o = &open{info: room.Info{Host: t.Player}}
	h.rooms[t.Room] = o
	o.Room = room.New(room.Config{Code: t.Room, Link: h.Link(t.Room), Save: h.save, Stats: &h.Stats,
		Info: func(i room.Info) {
			h.mu.Lock()
			o.info = i
			h.mu.Unlock()
		},
		Closed: func() {
			h.mu.Lock()
			delete(h.rooms, t.Room)
			people := o.info.People
			h.mu.Unlock()
			ctx, done := context.WithTimeout(context.Background(), 5*time.Second)
			defer done()
			if err := h.Dir.Drop(ctx, t.Room, people); err != nil {
				slog.Error("cannot report to the directory", "err", err)
			}
		}})
	return o
}

// phone is one connection.
type phone struct {
	out    chan []byte
	cancel context.CancelFunc
	closed atomic.Bool
	stats  *room.Stats
}

func (p *phone) Send(b []byte) {
	if p.closed.Load() {
		return
	}
	select {
	case p.out <- b:
	default:
		p.stats.Dropped.Add(1)
		p.cancel() // too far behind to catch up
	}
}

// Close lets what was sent before it go out first.
func (p *phone) Close() {
	if !p.closed.Swap(true) {
		select {
		case p.out <- nil:
		default:
			p.cancel()
		}
	}
}

func (h *Host) count(address string, by int) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	if by > 0 && h.addresses[address] >= h.PerAddress {
		return false
	}
	if h.addresses[address] += by; h.addresses[address] <= 0 {
		delete(h.addresses, address)
	}
	return true
}

func (h *Host) ServeHTTP(w http.ResponseWriter, req *http.Request) {
	address := api.Address(req, h.TrustProxy)
	if !h.count(address, 1) {
		http.Error(w, "too many connections", http.StatusTooManyRequests)
		return
	}
	defer h.count(address, -1)
	// From any page: what lets a phone in is its ticket, never a cookie. The page
	// inside the iPhone app has an address of its own.
	ws, err := websocket.Accept(w, req, &websocket.AcceptOptions{InsecureSkipVerify: true})
	if err != nil {
		return
	}
	ws.SetReadLimit(4 << 10)
	ctx, cancel := context.WithCancel(context.Background())
	p := &phone{out: make(chan []byte, 128), cancel: cancel, stats: &h.Stats}
	h.Stats.People.Add(1)
	defer h.Stats.People.Add(-1)
	defer ws.CloseNow()
	defer cancel()
	go func() {
		defer cancel()
		for {
			select {
			case b := <-p.out:
				if b == nil {
					ws.Close(websocket.StatusNormalClosure, "")
					return
				}
				wctx, done := context.WithTimeout(ctx, 5*time.Second)
				err := ws.Write(wctx, websocket.MessageText, b)
				done()
				if err != nil {
					return
				}
			case <-ctx.Done():
				return
			}
		}
	}()
	read := func() (m room.In, ok bool) {
		rctx, done := context.WithTimeout(ctx, quiet)
		defer done()
		_, b, err := ws.Read(rctx)
		if err != nil {
			return m, false
		}
		return m, json.Unmarshal(b, &m) == nil
	}
	m, ok := read()
	if !ok {
		return
	}
	// Turned away: say why, and wait for the phone to hang up.
	refuse := func(why string) {
		room.No(p, why)
		<-ctx.Done()
	}
	if m.T != "join" || m.V != room.Version {
		refuse("your game is too old for this. update it first.")
		return
	}
	t, err := ticket.Read(h.Key, m.Ticket)
	if err != nil {
		refuse("this invite has run out. join again with the code.")
		return
	}
	var in *open
	if t.Server == h.ID {
		in = h.room(ctx, t)
	}
	if in == nil || !in.Join(p, room.Player{ID: t.Player, Name: t.Name, Look: m.Look}) {
		refuse("that room is gone. if we broke it, nobody loses.")
		return
	}
	defer in.Gone(p)
	second, n := time.Now(), 0
	for {
		m, ok := read()
		if !ok {
			return
		}
		if now := time.Now(); now.Sub(second) > time.Second {
			second, n = now, 0
		}
		if n++; n > perSecond {
			return
		}
		in.Tell(p, m)
	}
}

// Metrics writes the numbers in the format Prometheus reads.
func (h *Host) Metrics(w io.Writer) {
	s := &h.Stats
	for _, x := range []struct {
		name, kind string
		v          any
	}{
		{"rooms", "gauge", s.Rooms.Load()},
		{"connections", "gauge", s.People.Load()},
		{"races_total", "counter", s.Races.Load()},
		{"steps_total", "counter", s.Steps.Load()},
		{"steps_late_total", "counter", s.Late.Load()},
		{"step_worst_seconds", "gauge", time.Duration(s.Worst.Swap(0)).Seconds()},
		{"messages_sent_total", "counter", s.Sent.Load()},
		{"phones_too_slow_total", "counter", s.Dropped.Load()},
		{"results_unsaved", "gauge", h.unsaved.Load()},
	} {
		fmt.Fprintf(w, "# TYPE wrongway_%s %s\nwrongway_%s %v\n", x.name, x.kind, x.name, x.v)
	}
}
