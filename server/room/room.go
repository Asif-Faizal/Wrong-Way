// Package room runs one lobby and its races. Each room is a single goroutine
// that owns all of its state, so there are no locks.
package room

import (
	"encoding/json"
	"math/rand/v2"
	"strings"
	"time"

	"github.com/Asif-Faizal/wrong-way/server/race"
)

const (
	countFrom  = 3 // seconds
	awayLimit  = time.Minute
	emptyLimit = 2 * time.Minute
	nameLimit  = 12
	letters    = "BCDFGHJKLMNPQRSTVWXZ" // no vowels, so no words
)

// Conn is one phone. Send must not block: a phone that cannot keep up is
// dropped, and may come back with its token.
type Conn interface {
	Send([]byte)
	Close()
}

// In is a message from a phone.
type In struct {
	T     string `json:"t"`
	Name  string `json:"name"`
	Code  string `json:"code"`
	Token string `json:"token"`
	On    bool   `json:"on"`
	N     int    `json:"n"`
	Dir   string `json:"d"`
	Seq   int    `json:"q"`
	Slot  int    `json:"s"`
	At    int64  `json:"at"`
}

type member struct {
	name, token string
	conn        Conn
	bot, ready  bool
	points      int
	left        time.Time
}

type envelope struct {
	conn Conn
	in   In
	gone bool
}

type Room struct {
	Code string

	inbox   chan envelope
	done    chan struct{}
	url     string
	log     func(any)
	members []*member
	state   string // lobby, count or race
	race    *race.Race
	racers  []*member // who is who in the current race
	count   time.Time
	started time.Time
	stepped int
	shown   int
	races   int
	results any
	empty   time.Time
	seed    func() uint64
}

func New(code, url string, log func(any), onClose func()) *Room {
	r := &Room{Code: code, url: url, log: log, inbox: make(chan envelope, 256), done: make(chan struct{}),
		state: "lobby", empty: time.Now(), seed: rand.Uint64}
	go func() {
		r.run()
		onClose()
	}()
	return r
}

func NewCode() string {
	b := make([]byte, 5)
	for i := range b {
		b[i] = letters[rand.IntN(len(letters))]
	}
	return string(b)
}

// Tell passes a message to the room. False once the room has closed.
func (r *Room) Tell(c Conn, in In) bool { return r.send(envelope{conn: c, in: in}) }
func (r *Room) Gone(c Conn)             { r.send(envelope{conn: c, gone: true}) }

func (r *Room) send(e envelope) bool {
	select {
	case r.inbox <- e:
		return true
	case <-r.done:
		return false
	}
}

func (r *Room) run() {
	defer close(r.done)
	tick := time.NewTicker(time.Second / race.TicksPerS)
	defer tick.Stop()
	for {
		select {
		case e := <-r.inbox:
			if e.gone {
				r.drop(e.conn)
			} else {
				r.handle(e.conn, e.in)
			}
		case now := <-tick.C:
			if !r.step(now) {
				return
			}
		}
	}
}

func (r *Room) step(now time.Time) bool {
	switch r.state {
	case "lobby":
		kept := r.members[:0]
		for _, m := range r.members {
			if m.bot || m.conn != nil || now.Sub(m.left) < awayLimit {
				kept = append(kept, m)
			}
		}
		if len(kept) != len(r.members) {
			r.members = kept
			r.tellAll()
		}
	case "count":
		left := int(r.count.Sub(now).Seconds() + 0.999)
		if left != r.shown {
			r.shown = left
			r.all(map[string]any{"t": "count", "n": max(0, left)})
		}
		if left <= 0 {
			r.state, r.started, r.stepped = "race", now, 0
		}
	case "race":
		// By the clock, so a late timer does not slow the race down.
		want := int(now.Sub(r.started) * race.TicksPerS / time.Second)
		for ; r.stepped < want && !r.race.Over; r.stepped++ {
			r.race.Step()
		}
		if len(r.race.Events) > 0 || r.race.Tick%6 == 0 || r.race.Over {
			r.snapshot()
		}
		if r.race.Over {
			r.finish()
		}
	}
	for _, m := range r.members {
		if m.conn != nil {
			r.empty = now
		}
	}
	return now.Sub(r.empty) < emptyLimit
}

func (r *Room) find(c Conn) *member {
	for _, m := range r.members {
		if m.conn == c && !m.bot {
			return m
		}
	}
	return nil
}

func (r *Room) racer(m *member) int {
	for i, x := range r.racers {
		if x == m && r.state == "race" {
			return i
		}
	}
	return -1
}

func (r *Room) drop(c Conn) {
	if m := r.find(c); m != nil {
		m.conn, m.ready, m.left = nil, false, time.Now()
		r.tellAll()
	}
}

func (r *Room) handle(c Conn, in In) {
	if in.T == "join" {
		r.join(c, in)
		return
	}
	m := r.find(c)
	if m == nil {
		return
	}
	switch in.T {
	case "ready":
		if r.state == "lobby" {
			m.ready = in.On
			r.tellAll()
			r.maybeStart()
		}
	case "bot":
		if r.state == "lobby" {
			r.bots(in.N)
			r.tellAll()
		}
	case "swipe":
		if i := r.racer(m); i >= 0 {
			r.race.Swipe(i, in.Dir, in.Seq)
		}
	case "throw":
		if i := r.racer(m); i >= 0 {
			r.race.Throw(i, in.Slot, in.Dir)
		}
	case "ping":
		c.Send(pack(map[string]any{"t": "pong", "at": in.At}))
	}
}

func (r *Room) join(c Conn, in In) {
	var m *member
	for _, x := range r.members {
		if in.Token != "" && x.token == in.Token {
			m = x
			if m.conn != nil && m.conn != c {
				m.conn.Close()
			}
		}
	}
	if m == nil {
		if len(r.members) >= race.MaxPlayers {
			r.dropBot()
		}
		if len(r.members) >= race.MaxPlayers {
			c.Send(pack(map[string]any{"t": "no", "why": "this room is full."}))
			return
		}
		m = &member{name: r.freeName(in.Name), token: NewCode() + NewCode() + NewCode()}
		r.members = append(r.members, m)
	}
	m.conn = c
	r.tellAll()
	if r.state != "lobby" {
		r.track(m)
	}
}

func (r *Room) freeName(want string) string {
	name := []rune(strings.ToLower(strings.TrimSpace(want)))
	if len(name) > nameLimit {
		name = name[:nameLimit]
	}
	if len(name) == 0 {
		name = []rune("nobody")
	}
	base, out := string(name), string(name)
	for n := 2; r.taken(out); n++ {
		out = base + " " + string(rune('0'+n))
	}
	return out
}

func (r *Room) taken(name string) bool {
	for _, m := range r.members {
		if m.name == name {
			return true
		}
	}
	return false
}

func (r *Room) bots(n int) {
	if n < 0 {
		r.dropBot()
	} else if len(r.members) < race.MaxPlayers {
		for _, name := range []string{"gary", "linda", "steve", "brenda", "keith", "sharon"} {
			if !r.taken(name) {
				r.members = append(r.members, &member{name: name, bot: true, ready: true})
				return
			}
		}
	}
}

func (r *Room) dropBot() {
	for i := len(r.members) - 1; i >= 0; i-- {
		if r.members[i].bot {
			r.members = append(r.members[:i], r.members[i+1:]...)
			return
		}
	}
}

func (r *Room) maybeStart() {
	var in []*member
	people := 0
	for _, m := range r.members {
		if m.bot {
			in = append(in, m)
		} else if m.conn != nil {
			if !m.ready {
				return
			}
			people++
			in = append(in, m)
		}
	}
	if people == 0 || len(in) < 2 {
		return
	}
	seed := r.seed()
	var ps []*race.Player
	for i, m := range in {
		p := &race.Player{Name: m.name}
		if m.bot {
			p.Bot = race.NewBot(0.85+0.3*rand.Float64(), seed+uint64(i))
		}
		ps = append(ps, p)
	}
	r.racers = in
	r.race = race.New(race.NewTrack(seed), ps)
	r.races++
	r.state, r.count, r.shown = "count", time.Now().Add(countFrom*time.Second), -1
	r.tellAll()
	for _, m := range in {
		r.track(m)
	}
}

func (r *Room) finish() {
	order := r.race.Order()
	type line struct {
		Name    string         `json:"name"`
		Bot     bool           `json:"bot"`
		Seconds float64        `json:"seconds"` // 0 if they never got there
		Points  int            `json:"points"`
		Hits    map[string]int `json:"hits"`
		Missed  int            `json:"missed"`
		race.Stats
	}
	var out []line
	for place, i := range order {
		p, m := r.race.Players[i], r.racers[i]
		l := line{Name: p.Name, Bot: m.bot, Hits: map[string]int{}, Stats: p.Stats, Missed: p.Stats.Throws}
		if p.State == race.Finished {
			l.Seconds = float64(p.FinishTick) / race.TicksPerS
			m.points += len(order) - place - 1
		}
		l.Points = m.points
		for j, n := range p.Stats.Hits {
			l.Hits[r.race.Players[j].Name] = n
			l.Missed -= n
		}
		l.Missed = max(0, l.Missed)
		out = append(out, l)
	}
	r.results = out
	r.log(map[string]any{"at": time.Now().Format(time.RFC3339), "room": r.Code, "race": r.races,
		"seed": r.race.Track.Seed, "seconds": float64(r.race.Tick) / race.TicksPerS, "players": out})
	r.state = "lobby"
	for _, m := range r.members {
		m.ready = m.bot
	}
	r.tellAll()
}

// --- what phones are told --------------------------------------------------------

func pack(v any) []byte {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err) // only our own types get here
	}
	return b
}

func (r *Room) all(v any) {
	b := pack(v)
	for _, m := range r.members {
		if m.conn != nil {
			m.conn.Send(b)
		}
	}
}

func (r *Room) tellAll() {
	type who struct {
		Name   string `json:"name"`
		Bot    bool   `json:"bot"`
		Ready  bool   `json:"ready"`
		Here   bool   `json:"here"`
		Points int    `json:"points"`
	}
	list := []who{}
	for _, m := range r.members {
		list = append(list, who{m.name, m.bot, m.ready, m.bot || m.conn != nil, m.points})
	}
	for i, m := range r.members {
		if m.conn != nil {
			m.conn.Send(pack(map[string]any{"t": "room", "code": r.Code, "url": r.url, "state": r.state,
				"you": i, "token": m.token, "players": list, "results": r.results, "races": r.races}))
		}
	}
}

// track sends everything needed to draw the race, now or halfway through.
func (r *Room) track(m *member) {
	rc := r.race
	rows := make([]string, len(rc.Track.Rows))
	for i, x := range rc.Track.Rows {
		rows[i] = string(x)
	}
	var walls, duds, boxes [][3]int
	for c, until := range rc.Walls {
		walls = append(walls, [3]int{c.X, c.Y, until})
	}
	for c := range rc.Duds {
		duds = append(duds, [3]int{c.X, c.Y, 0})
	}
	for c, at := range rc.Boxes {
		boxes = append(boxes, [3]int{c.X, c.Y, at})
	}
	names := make([]string, len(r.racers))
	you := -1
	for i, x := range r.racers {
		names[i] = x.name
		if x == m {
			you = i
		}
	}
	if m.conn != nil {
		m.conn.Send(pack(map[string]any{"t": "track", "rows": rows, "beams": rc.Track.Beams, "lines": rc.Track.Lines,
			"walls": walls, "duds": duds, "boxes": boxes, "gates": rc.Gates, "names": names, "you": you, "s": r.view()}))
	}
}

// view is everyone's state: x, y, state, last swipe dealt with, blinking
// until, effect, effect until, powers held.
func (r *Room) view() map[string]any {
	ps := make([][]any, len(r.race.Players))
	for i, p := range r.race.Players {
		held := p.Held
		if held == nil {
			held = []string{}
		}
		ps[i] = []any{p.Pos.X, p.Pos.Y, p.State, p.Ack, p.BlinkUntil, p.Effect, p.EffectUntil, held}
	}
	return map[string]any{"n": r.race.Tick, "p": ps, "end": r.race.EndAt}
}

func (r *Room) snapshot() {
	v := r.view()
	v["t"], v["e"] = "s", r.race.Events
	r.all(v)
	r.race.Events = nil
}
