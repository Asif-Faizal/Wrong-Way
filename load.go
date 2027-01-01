package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"math/rand/v2"
	"os"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"

	"github.com/Asif-Faizal/wrong-way/server/directory"
	"github.com/Asif-Faizal/wrong-way/server/room"
	"github.com/Asif-Faizal/wrong-way/server/ticket"
)

// load fills a room server with races and plays them over real connections. It
// needs the server's SECRET and VALKEY_URL, so nobody else can do this.
func load(args []string) error {
	f := flag.NewFlagSet("load", flag.ExitOnError)
	rooms := f.Int("rooms", 1000, "how many rooms")
	each := f.Int("players", 4, "players in each")
	length := f.Duration("for", time.Minute, "how long to play once everyone is in")
	ramp := f.Duration("ramp", 20*time.Second, "how long to let everyone in")
	f.Parse(args)
	ctx := context.Background()
	key := []byte(os.Getenv("SECRET"))
	dir, err := directory.NewValkey(os.Getenv("VALKEY_URL"))
	if err != nil {
		return err
	}
	var racing, lost, messages, bytes atomic.Int64
	var delays sync.Map // tenths of milliseconds -> *atomic.Int64
	var wg sync.WaitGroup
	end := time.Now().Add(*ramp + *length)
	run, stop := context.WithDeadline(ctx, end)
	defer stop()

	player := func(url, code, server string, n int) {
		defer wg.Done()
		id := fmt.Sprintf("00000000-0000-7000-8000-%06x%06x", rand.Uint32()&0xffffff, n)
		ws, _, err := websocket.Dial(run, url, nil)
		if err != nil {
			lost.Add(1)
			return
		}
		defer ws.CloseNow()
		ws.SetReadLimit(1 << 20)
		say := func(v map[string]any) bool {
			b, _ := json.Marshal(v)
			return ws.Write(run, websocket.MessageText, b) == nil
		}
		say(map[string]any{"t": "join", "v": room.Version, "ticket": ticket.Sign(key, ticket.Ticket{Player: id, Name: "bot", Room: code, Server: server})})
		in := make(chan struct{})
		go func() { // about two swipes a second, a throw now and then
			<-in
			for q := 1; ; q++ {
				select {
				case <-run.Done():
					return
				case <-time.After(time.Duration(300+rand.IntN(400)) * time.Millisecond):
				}
				say(map[string]any{"t": "swipe", "d": []string{"u", "u", "u", "l", "r"}[rand.IntN(5)], "q": q})
				if q%9 == 0 {
					say(map[string]any{"t": "throw", "s": 0, "d": "u"})
				}
				if q%8 == 0 {
					say(map[string]any{"t": "ping", "at": time.Now().UnixMicro()})
				}
			}
		}()
		ready := false
		for {
			_, b, err := ws.Read(run)
			if err != nil {
				if run.Err() == nil {
					lost.Add(1)
				}
				return
			}
			messages.Add(1)
			bytes.Add(int64(len(b)))
			var m struct {
				T, State string
				At       int64
				Players  []any
			}
			if len(b) > 6 && string(b[:6]) == `{"t":"s` {
				continue
			}
			json.Unmarshal(b, &m)
			switch m.T {
			case "pong":
				c, _ := delays.LoadOrStore((time.Now().UnixMicro()-m.At)/100, &atomic.Int64{})
				c.(*atomic.Int64).Add(1)
			case "room":
				if m.State == "lobby" && len(m.Players) == *each {
					say(map[string]any{"t": "again"})
				}
				if m.State == "race" && !ready {
					ready = true
					racing.Add(1)
					close(in)
				}
			case "no":
				lost.Add(1)
				return
			}
		}
	}

	for i := range *rooms {
		s, ok, err := dir.Pick(ctx)
		if err != nil || !ok {
			return fmt.Errorf("no room server: %w", err)
		}
		code := fmt.Sprintf("L%04d", i)
		if ok, err := dir.Claim(ctx, directory.Room{Code: code, Server: s.ID}); err != nil || !ok {
			return fmt.Errorf("room %s is taken, wait a minute (%v)", code, err)
		}
		for n := range *each {
			wg.Add(1)
			go player(s.URL, code, s.ID, n)
		}
		time.Sleep(*ramp / time.Duration(*rooms))
	}
	time.Sleep(5 * time.Second)
	before, from := messages.Load(), time.Now()
	fmt.Printf("%d of %d players are racing\n", racing.Load(), *rooms**each)
	time.Sleep(time.Until(end) - time.Second)
	rate := float64(messages.Load()-before) / time.Since(from).Seconds()
	wg.Wait()
	var all, sum int64
	top := int64(0)
	delays.Range(func(k, v any) bool { all += v.(*atomic.Int64).Load(); top = max(top, k.(int64)); return true })
	at := func(part float64) float64 {
		sum = 0
		for k := int64(0); k <= top; k++ {
			if c, ok := delays.Load(k); ok {
				if sum += c.(*atomic.Int64).Load(); float64(sum) >= part*float64(all) {
					return float64(k) / 10
				}
			}
		}
		return float64(top) / 10
	}
	fmt.Printf("lost %d. %.0f messages a second, %.0f bytes each. answers: half within %.1f ms, 99%% within %.1f ms, all within %.1f ms\n",
		lost.Load(), rate, float64(bytes.Load())/float64(max(1, messages.Load())), at(.5), at(.99), float64(top)/10)
	return nil
}
