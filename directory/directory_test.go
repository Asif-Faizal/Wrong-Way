package directory

import (
	"context"
	"fmt"
	"os"
	"testing"
	"time"
)

// Both kinds have to behave the same. TEST_VALKEY_URL turns on the second.
func TestDirectory(t *testing.T) {
	run := func(name string, d Directory) { t.Run(name, func(t *testing.T) { check(t, d) }) }
	run("memory", NewMemory())
	if url := os.Getenv("TEST_VALKEY_URL"); url != "" {
		d, err := NewValkey(url)
		if err != nil {
			t.Fatal(err)
		}
		d.c.FlushDB(context.Background())
		run("valkey", d)
	}
}

func check(t *testing.T, d Directory) {
	ctx := context.Background()
	ok := func(yes bool, err error, what string) {
		t.Helper()
		if err != nil || !yes {
			t.Fatal(what, err)
		}
	}
	_, found, err := d.Pick(ctx)
	ok(!found, err, "a server out of nowhere")
	for i, n := range []int{5, 2, 0} {
		err := d.Report(ctx, Server{ID: fmt.Sprint("s", i), Rooms: n, Draining: n == 0}, nil)
		ok(true, err, "report")
	}
	s, found, err := d.Pick(ctx)
	ok(found && s.ID == "s1", err, "not the emptiest one that takes rooms: "+s.ID)
	free, err := d.Claim(ctx, Room{Code: "BBBBB", Server: "s1", Host: "a"})
	ok(free, err, "claim")
	free, err = d.Claim(ctx, Room{Code: "BBBBB", Server: "s0", Host: "b"})
	ok(!free, err, "claimed twice")
	var many []Room
	for i := range 450 {
		many = append(many, Room{Code: fmt.Sprint("R", i), Server: "s1", People: []string{fmt.Sprint("p", i)}})
	}
	ok(true, d.Report(ctx, Server{ID: "s1", Rooms: 450}, many), "report")
	r, found, err := d.Find(ctx, "R449")
	ok(found && r.Server == "s1", err, "find")
	ok(true, d.Seen(ctx, "x"), "seen")
	who, err := d.Who(ctx, []string{"p3", "x", "z"})
	ok(who["p3"] == Presence{true, "R3"} && who["x"] == Presence{true, ""} && who["z"] == Presence{}, err, fmt.Sprint(who))
	ok(true, d.Drop(ctx, "R3", []string{"p3", "p4"}), "drop")
	who, err = d.Who(ctx, []string{"p3", "p4"})
	ok(who["p3"].Room == "" && who["p4"].Room == "R4", err, fmt.Sprint(who))
	now := time.Now()
	ok(true, d.Invite(ctx, "x", Invite{"a", "sam", "OLD", now.Add(-time.Second)}), "invite")
	ok(true, d.Invite(ctx, "x", Invite{"b", "raj", "R4", now}), "invite")
	ok(true, d.Invite(ctx, "x", Invite{"a", "sam", "R5", now.Add(time.Second)}), "invite")
	list, err := d.Invites(ctx, "x")
	ok(len(list) == 2 && list[0].Code == "R5" && list[1].From == "raj", err, fmt.Sprint(list))
	ok(true, d.Forget(ctx, "x", "a"), "forget")
	list, err = d.Invites(ctx, "x")
	ok(len(list) == 1, err, fmt.Sprint(list))
	for i := range 4 {
		yes, err := d.Allow(ctx, "k", 3, 300*time.Millisecond)
		ok(yes == (i < 3), err, fmt.Sprint("allow ", i))
	}
	time.Sleep(350 * time.Millisecond)
	yes, err := d.Allow(ctx, "k", 3, time.Second)
	ok(yes, err, "a limit that never ends")
	ok(true, d.Leave(ctx, "s1"), "leave")
	s, found, err = d.Pick(ctx)
	ok(found && s.ID == "s0", err, "picked a server that left")
}
