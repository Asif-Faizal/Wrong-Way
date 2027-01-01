package room

import (
	"encoding/json"
	"fmt"
	"sync"
	"testing"
	"time"

	"github.com/Asif-Faizal/wrong-way/server/race"
	"github.com/Asif-Faizal/wrong-way/server/store"
)

type fake struct {
	mu     sync.Mutex
	got    []map[string]any
	closed bool
}

func (f *fake) Send(b []byte) {
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		panic(fmt.Sprint(err, string(b)))
	}
	f.mu.Lock()
	f.got = append(f.got, m)
	f.mu.Unlock()
}

func (f *fake) Close() { f.mu.Lock(); f.closed = true; f.mu.Unlock() }

// wait returns the newest message of a type for which ok holds.
func (f *fake) wait(t *testing.T, kind string, ok func(map[string]any) bool) map[string]any {
	t.Helper()
	for end := time.Now().Add(8 * time.Second); time.Now().Before(end); time.Sleep(5 * time.Millisecond) {
		f.mu.Lock()
		for i := len(f.got) - 1; i >= 0; i-- {
			if m := f.got[i]; m["t"] == kind {
				if ok == nil || ok(m) {
					f.mu.Unlock()
					return m
				}
				break
			}
		}
		f.mu.Unlock()
	}
	t.Fatalf("no such %q message", kind)
	return nil
}

func players(n int) func(map[string]any) bool {
	return func(m map[string]any) bool { return len(m["players"].([]any)) == n }
}

func state(s string) func(map[string]any) bool {
	return func(m map[string]any) bool { return m["state"] == s }
}

func open() (*Room, chan store.Match) {
	saved := make(chan store.Match, 9)
	return New(Config{Code: "BCDFG", Link: "http://x/r/BCDFG", Save: func(m store.Match) { saved <- m }, Closed: func() {}}), saved
}

func (r *Room) enter(id string) *fake {
	f := &fake{}
	r.Join(f, Player{ID: id, Name: id})
	return f
}

func TestDoorCountdownRaceAndComingBack(t *testing.T) {
	t.Parallel()
	r, _ := open()
	a := r.enter("asif")
	b := &fake{}
	r.Join(b, Player{ID: "b", Name: "asif"})
	m := b.wait(t, "room", players(2))
	if n := m["players"].([]any)[1].(map[string]any)["name"]; n != "asif 2" || m["host"] != 0.0 || m["you"] != 1.0 {
		t.Fatal("two people called", n, m)
	}
	if b.wait(t, "track", nil)["lobby"] != true {
		t.Fatal("no lobby")
	}
	r.Tell(b, In{T: "swipe", Dir: "u", Seq: 7})
	b.wait(t, "s", func(m map[string]any) bool { return m["p"].([]any)[1].([]any)[3] == 7.0 })
	r.Tell(a, In{T: "again"})
	a.wait(t, "s", func(m map[string]any) bool { return len(m["ready"].([]any)) == 1 })
	r.Tell(b, In{T: "again"})
	b.wait(t, "count", func(m map[string]any) bool { return m["n"] == 3.0 })
	r.Tell(b, In{T: "swipe", Dir: "d", Seq: 8}) // stepping away cancels
	r.Tell(b, In{T: "swipe", Dir: "d", Seq: 9})
	r.Tell(b, In{T: "swipe", Dir: "d", Seq: 10})
	b.wait(t, "count", func(m map[string]any) bool { return m["n"] == -1.0 })
	r.Tell(b, In{T: "again"})
	b.wait(t, "room", state("race"))
	b.wait(t, "track", func(m map[string]any) bool { return m["lobby"] == false && m["you"] == 1.0 })
	b.wait(t, "s", func(m map[string]any) bool { return m["n"].(float64) > 5 })

	r.Gone(b)
	a.wait(t, "s", func(m map[string]any) bool { return m["p"].([]any)[1].([]any)[8] == 1.0 }) // asleep
	c := &fake{}
	r.Join(c, Player{ID: "b", Name: "asif"})
	if you := c.wait(t, "track", nil)["you"]; you != 1.0 {
		t.Fatalf("came back as %v", you)
	}
	c.wait(t, "s", func(m map[string]any) bool { return m["p"].([]any)[1].([]any)[8] == 0.0 })
	late := r.enter("late")
	if you := late.wait(t, "track", nil)["you"]; you != -1.0 {
		t.Fatalf("somebody late is player %v", you)
	}
	// One left: it ends, does not count, and the one who watched gets a place.
	r.Tell(c, In{T: "leave"})
	a.wait(t, "note", nil)
	a.wait(t, "room", func(m map[string]any) bool { return m["state"] == "lobby" && m["results"] == nil })
	late.wait(t, "track", func(m map[string]any) bool { return m["lobby"] == true && m["you"].(float64) >= 0 })
}

func TestHost(t *testing.T) {
	t.Parallel()
	r, _ := open()
	a, b := r.enter("a"), r.enter("b")
	r.Tell(b, In{T: "bot", N: 1})
	r.Tell(b, In{T: "kick", Seat: 0})
	r.Tell(a, In{T: "mischief", Mischief: "rude"})
	a.wait(t, "room", func(m map[string]any) bool { return m["mischief"] == "rude" && players(2)(m) })
	for range 8 {
		r.Tell(a, In{T: "bot", N: 1})
	}
	a.wait(t, "room", players(6))
	for i := range 4 {
		r.enter(fmt.Sprint("p", i)).wait(t, "track", nil) // bots make room
	}
	r.enter("z").wait(t, "no", nil)
	r.Tell(a, In{T: "kick", Seat: 1})
	b.wait(t, "no", nil)
	r.enter("b").wait(t, "no", nil) // and stays out
	r.Tell(a, In{T: "go"})          // nobody is slow yet
	r.Tell(a, In{T: "leave"})
	r.enter("y").wait(t, "room", func(m map[string]any) bool {
		return m["players"].([]any)[int(m["host"].(float64))].(map[string]any)["name"] == "p0"
	})
}

// The steps are driven by hand here, so a whole evening takes no time.
func TestResultsScoreAndEvening(t *testing.T) {
	saved := []store.Match{}
	r := &Room{Config: Config{Stats: &Stats{}, Save: func(m store.Match) { saved = append(saved, m) }}, score: map[string]int{}, kicked: map[string]bool{}, mischief: "normal"}
	r.openLobby(time.Now())
	a, b := &fake{}, &fake{}
	r.join(a, Player{ID: "a", Name: "asif"})
	r.join(b, Player{ID: "b", Name: "sam"})
	r.bots(1)
	for n := 1; n <= 3; n++ {
		r.world.ToDoor(0)
		r.world.ToDoor(1)
		r.startRace(time.Now())
		ps := r.world.Players
		ps[1].Stats.Hits[0] = 4
		ps[0].Stats.Hits[2] = 1
		end := len(r.world.Track.Rows) - 1
		for i, x := range []int{2, 4, 6} {
			ps[i].Pos = race.Cell{X: x, Y: end - 1}
			if i == 2 {
				ps[i].Pos.Y = 20
			}
		}
		r.world.Swipe(0, "u", 1)
		r.world.Step()
		for !r.world.Over {
			r.world.Step()
		}
		r.finish(time.Now())
		m := saved[n-1]
		if len(saved) != n || len(m.Players) != 2 || m.Racers != 3 || m.Players[0].PlayerID != "a" || m.Players[0].FinishMS == nil {
			t.Fatalf("%+v", saved)
		}
		for _, p := range m.Players {
			if p.PlayerID == "b" && p.Hits["a"] != 4 {
				t.Fatal(p)
			}
		}
		if r.results.Lines[0].Points != 10*n || (r.results.Evening != "") != (n == 3) {
			t.Fatalf("race %d: %+v", n, r.results)
		}
	}
	if len(r.score) != 0 {
		t.Fatal("the next evening does not start at 0", r.score)
	}
}

func TestDrain(t *testing.T) {
	t.Parallel()
	r, _ := open()
	a := r.enter("a")
	r.Tell(a, In{T: "bot", N: 1})
	r.Tell(a, In{T: "again"})
	a.wait(t, "room", state("race"))
	r.Drain()
	a.wait(t, "s", func(m map[string]any) bool { return m["n"].(float64) > 30 }) // the race goes on
	r.Tell(a, In{T: "leave"})
	select {
	case <-r.done:
	case <-time.After(5 * time.Second):
		t.Fatal("still open")
	}
	if r.Join(&fake{}, Player{ID: "b", Name: "b"}) {
		t.Fatal("closed and still takes people")
	}
}

func TestNonsenseIsIgnored(t *testing.T) {
	t.Parallel()
	r, _ := open()
	stranger := &fake{}
	r.Tell(stranger, In{T: "swipe", Dir: "u"})
	a := r.enter("a")
	nonsense := []In{{T: "swipe", Dir: "x"}, {T: "throw", Slot: -4, Dir: "u"}, {T: "throw", Slot: 9}, {T: "say", N: -1}, {T: "say", N: 99},
		{T: "kick", Seat: -1}, {T: "kick", Seat: 77}, {T: "kick", Seat: 0}, {T: "mischief", Mischief: "?"}, {T: "bot", N: -5}, {T: "go"}, {T: "what"}}
	for _, in := range append(nonsense, In{T: "bot", N: 1}, In{T: "again"}) {
		r.Tell(a, in)
	}
	a.wait(t, "room", state("race"))
	for _, in := range append(nonsense, In{T: "again"}, In{T: "bot", N: 1}) {
		r.Tell(a, in)
	}
	a.wait(t, "s", func(m map[string]any) bool { return m["n"].(float64) > 30 })
}

func TestLooksReachTheOthers(t *testing.T) {
	t.Parallel()
	r, _ := open()
	a, b := r.enter("a"), &fake{}
	r.Join(b, Player{ID: "b", Name: "b", Look: Look{"hat": "cone", "pet": "<b>", "top": "x\n"}})
	hat := func(v any) bool { l, ok := v.(map[string]any); return ok && len(l) == 1 && l["hat"] == "cone" }
	a.wait(t, "room", func(m map[string]any) bool {
		return players(2)(m) && hat(m["players"].([]any)[1].(map[string]any)["look"])
	})
	c := r.enter("c")
	if l := c.wait(t, "track", nil)["looks"].([]any); !hat(l[1]) || l[3] != nil {
		t.Fatal("looks", l)
	}
	if n := len((Look{"a": "1", "b": "1", "c": "1", "d": "1", "e": "1", "f": "1", "g": "1", "h": "1", "i": "1", "j": "1", "k": "1", "l": "1", "m": "1"}).clean()); n != 0 {
		t.Fatal("too much luggage", n)
	}
}
