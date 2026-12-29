package room

import (
	"encoding/json"
	"sync"
	"testing"
	"time"
)

type fake struct {
	mu     sync.Mutex
	got    []map[string]any
	closed bool
}

func (f *fake) Send(b []byte) {
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		panic(err)
	}
	f.mu.Lock()
	f.got = append(f.got, m)
	f.mu.Unlock()
}

func (f *fake) Close() { f.mu.Lock(); f.closed = true; f.mu.Unlock() }

// wait returns the newest message of a type for which ok holds.
func (f *fake) wait(t *testing.T, kind string, ok func(map[string]any) bool) map[string]any {
	t.Helper()
	for end := time.Now().Add(6 * time.Second); time.Now().Before(end); time.Sleep(5 * time.Millisecond) {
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
	t.Fatalf("no %q message", kind)
	return nil
}

func players(n int) func(map[string]any) bool {
	return func(m map[string]any) bool { return len(m["players"].([]any)) == n }
}

func open() *Room { return New(NewCode(), "http://x", func(any) {}, func() {}) }

func TestRaceStartsWhenEverybodyIsReadyAndYouCanComeBack(t *testing.T) {
	t.Parallel()
	r := open()
	a, b := &fake{}, &fake{}
	r.Tell(a, In{T: "join", Name: "Asif"})
	r.Tell(b, In{T: "join", Name: "asif"})
	m := b.wait(t, "room", players(2))
	if n := m["players"].([]any)[1].(map[string]any)["name"]; n != "asif 2" {
		t.Fatalf("two people called %v", n)
	}
	token := m["token"].(string)
	r.Tell(a, In{T: "ready", On: true})
	a.wait(t, "room", func(m map[string]any) bool { return m["players"].([]any)[0].(map[string]any)["ready"] == true })
	if len(a.got) > 0 && a.got[len(a.got)-1]["t"] == "track" {
		t.Fatal("started without the second player")
	}
	r.Tell(b, In{T: "ready", On: true})
	b.wait(t, "track", nil)
	b.wait(t, "s", nil)
	r.Tell(b, In{T: "swipe", Dir: "u", Seq: 7})
	b.wait(t, "s", func(m map[string]any) bool { return m["p"].([]any)[1].([]any)[3] == 7.0 })
	r.Gone(b)
	c := &fake{}
	r.Tell(c, In{T: "join", Token: token})
	if you := c.wait(t, "track", nil)["you"]; you != 1.0 {
		t.Fatalf("came back as %v", you)
	}
	late := &fake{}
	r.Tell(late, In{T: "join", Name: "late"})
	if you := late.wait(t, "track", nil)["you"]; you != -1.0 {
		t.Fatalf("somebody late is player %v", you)
	}
}

func TestSixAtMostAndBotsMakeRoom(t *testing.T) {
	t.Parallel()
	r := open()
	a := &fake{}
	r.Tell(a, In{T: "join", Name: "a"})
	for range 8 {
		r.Tell(a, In{T: "bot", N: 1})
	}
	a.wait(t, "room", players(6))
	for range 5 {
		b := &fake{}
		r.Tell(b, In{T: "join", Name: "b"})
		b.wait(t, "room", players(6))
	}
	z := &fake{}
	r.Tell(z, In{T: "join", Name: "z"})
	z.wait(t, "no", nil)
}

func TestNonsenseIsIgnored(t *testing.T) {
	t.Parallel()
	r := open()
	a := &fake{}
	r.Tell(a, In{T: "swipe", Dir: "u"})
	r.Tell(a, In{T: "join", Name: "  a very very long name indeed  "})
	for _, in := range []In{{T: "swipe", Dir: "x"}, {T: "throw", Slot: -4, Dir: "u"}, {T: "bot", N: 1}, {T: "ready", On: true}} {
		r.Tell(a, in)
	}
	a.wait(t, "s", nil)
	for _, in := range []In{{T: "swipe", Dir: "x"}, {T: "throw", Slot: -4, Dir: "u"}, {T: "throw", Slot: 9, Dir: ""}, {T: "ready", On: true}, {T: "what"}} {
		r.Tell(a, in)
	}
	a.wait(t, "s", func(m map[string]any) bool { return m["n"].(float64) > 30 })
}
