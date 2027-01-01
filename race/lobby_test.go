package race

import "testing"

func lobby(n int) *Race {
	ps := make([]*Player, MaxPlayers)
	for i := range ps {
		ps[i] = &Player{State: Absent}
	}
	r := NewLobby(7, ps)
	for i := range n {
		r.Enter(i, &Player{Name: "p"})
	}
	return r
}

func TestOneDoorIsRealAndTheOtherFolds(t *testing.T) {
	sides := map[int]bool{}
	for seed := range uint64(20) {
		sides[NewLobby(seed, nil).Lobby.real] = true
	}
	if len(sides) != 2 {
		t.Fatal("it is always the same door")
	}
	r := lobby(6)
	real, fake := 1, 7
	if r.Lobby.real == 1 {
		real, fake = fake, real
	}
	put(r, 0, real, 7)
	put(r, 1, fake, 7)
	r.Swipe(0, "u", 1)
	r.Swipe(1, "u", 1)
	run(r, 10)
	if !r.Ready(0) || r.Ready(1) {
		t.Fatal("ready is not the real door")
	}
	if r.Track.At(Cell{fake, 9}) != Sign || r.Track.At(Cell{real, 9}) != Door {
		t.Fatal("the wrong door folded")
	}
	// Shoving someone away from ready is allowed.
	put(r, 2, real-1, 8)
	if real == 7 {
		put(r, 0, 6, 8)
		put(r, 2, 7, 8)
		r.Swipe(2, "l", 1) // against the wall
		run(r, 10)
		if !r.Ready(0) {
			t.Fatal("shoved through a wall")
		}
	}
	put(r, 0, real, 8)
	put(r, 2, real, 9)
	r.Swipe(2, "d", 2)
	run(r, 10)
	if r.Ready(0) || !r.Ready(2) {
		t.Fatal("shoving did not work")
	}
	// "again" finds a place for all six.
	for i := range 6 {
		r.ToDoor(i)
	}
	for i := range 6 {
		if !r.Ready(i) {
			t.Fatal("no place at the door for", i)
		}
	}
}

func TestLobbyGoesOnForever(t *testing.T) {
	r := lobby(2)
	put(r, 0, 4, 4)
	r.Swipe(0, "u", 1) // the hole
	run(r, 10)
	if r.Players[0].State != Down {
		t.Fatal("the hole is not a hole")
	}
	run(r, 30*60*TicksPerS)
	if r.Over || r.Players[0].State != Running {
		t.Fatal("the lobby ended")
	}
	for c := range r.Boxes {
		put(r, 1, c.X, c.Y-1)
	}
	r.Swipe(1, "u", 1)
	run(r, 10)
	if len(r.Players[1].Held) != 1 || len(r.Boxes) != 1 {
		t.Fatal(r.Players[1].Held, r.Boxes)
	}
	r.Leave(0)
	r.Enter(0, &Player{Name: "new"})
	if r.Players[0].State != Running || r.Players[0].Pos.Y != 1 {
		t.Fatal(r.Players[0])
	}
}

func TestLeavingAndTies(t *testing.T) {
	r := flat(4, nil)
	r.Leave(3)
	for i := range 3 {
		put(r, i, i, 39)
	}
	r.Players[0].Points, r.Players[1].Points = 9, 3
	r.Swipe(0, "u", 1)
	r.Swipe(1, "u", 1)
	run(r, 1)
	if o := r.Order(); len(o) != 3 || o[0] != 1 || o[1] != 0 {
		t.Fatal("fewer points does not win a tie", o)
	}
	r.Leave(0)
	if r.Players[0].State != Finished {
		t.Fatal("lost a finish by leaving")
	}
	r.Leave(2)
	run(r, 1)
	if !r.Over {
		t.Fatal("waits for someone who left")
	}
}
