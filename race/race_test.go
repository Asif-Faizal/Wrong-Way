package race

import (
	"fmt"
	"os"
	"reflect"
	"runtime"
	"sync"
	"testing"
)

// flat is an empty track with a few tiles changed.
func flat(n int, set map[Cell]byte) *Race {
	t := &Track{Seed: 1, Lines: []int{1, 10}}
	for range 40 {
		t.Rows = append(t.Rows, row(Floor))
	}
	t.Rows = append(t.Rows, row(Finish))
	for c, tile := range set {
		t.Rows[c.Y][c.X] = tile
	}
	var ps []*Player
	for i := range n {
		ps = append(ps, &Player{Name: fmt.Sprint("p", i)})
	}
	return New(t, ps, Mischief["normal"])
}

func run(r *Race, ticks int) {
	for range ticks {
		r.Step()
	}
}

func put(r *Race, i, x, y int) { r.Players[i].Pos = Cell{x, y} }

func at(t *testing.T, r *Race, i, x, y int) {
	t.Helper()
	if got := r.Players[i].Pos; got != (Cell{x, y}) {
		t.Fatalf("player %d at %v, want %d,%d", i, got, x, y)
	}
}

func TestOneSwipeIsOneTile(t *testing.T) {
	r := flat(1, nil)
	put(r, 0, 4, 2)
	r.Swipe(0, "u", 1)
	run(r, 60)
	at(t, r, 0, 4, 3)
	if r.Players[0].Ack != 1 {
		t.Fatal("swipe was not acknowledged")
	}
	for s := range 3 {
		r.Swipe(0, "l", 2+s)
	}
	run(r, 60)
	at(t, r, 0, 2, 3) // two wait, the third is dropped, as in the levels
}

func TestFallComesBackAfterTwoSecondsAndBlinksForFive(t *testing.T) {
	for _, tile := range []byte{Gap, Trap} {
		r := flat(2, map[Cell]byte{{4, 13}: tile})
		put(r, 0, 4, 12)
		put(r, 1, 0, 1)
		r.Players[0].line = 10
		r.Swipe(0, "u", 1)
		run(r, 1)
		if r.Players[0].State != Down {
			t.Fatal("did not fall")
		}
		run(r, downTicks-1)
		if r.Players[0].State != Down {
			t.Fatal("back too early")
		}
		run(r, 1)
		if r.Players[0].State != Running {
			t.Fatal("not back after 2 seconds")
		}
		at(t, r, 0, 4, 10)
		put(r, 1, 4, 8)
		run(r, blinkTicks-40)
		throwAt(r, 1, Lag, "u")
		run(r, 30)
		if r.Players[0].Effect != "" {
			t.Fatal("a power touched a blinking player")
		}
		run(r, 60)
		throwAt(r, 1, Lag, "u")
		run(r, 30)
		if r.Players[0].Effect != Lag {
			t.Fatal("a power should work once the blinking stops")
		}
	}
}

func throwAt(r *Race, i int, power, dir string) {
	r.Players[i].Held = []string{power}
	r.Throw(i, 0, dir)
}

func TestTrapsStillCatchABlinkingPlayer(t *testing.T) {
	r := flat(1, map[Cell]byte{{4, 3}: Gap})
	put(r, 0, 4, 2)
	r.Players[0].BlinkUntil = 9999
	r.Swipe(0, "u", 1)
	run(r, 1)
	if r.Players[0].State != Down {
		t.Fatal("blinking should not save you from a gap")
	}
}

func TestLaser(t *testing.T) {
	r := flat(1, nil)
	r.beams[3] = Beam{Y: 3, Every: 240, On: 60, Offset: 100}
	put(r, 0, 4, 3)
	run(r, 99)
	if r.Players[0].State != Running {
		t.Fatal("zapped while it was off")
	}
	run(r, 1)
	if r.Players[0].State != Down {
		t.Fatal("not zapped")
	}
}

func TestCrackedFloorBreaksBehindYou(t *testing.T) {
	r := flat(1, map[Cell]byte{{4, 3}: Cracked})
	put(r, 0, 4, 2)
	r.Swipe(0, "u", 1)
	r.Swipe(0, "u", 2)
	run(r, 30)
	at(t, r, 0, 4, 4)
	if r.Track.At(Cell{4, 3}) != Gap {
		t.Fatal("it should be gone")
	}
}

func TestThrowHitsOrMissesAndTheMissStays(t *testing.T) {
	r := flat(3, nil)
	put(r, 0, 4, 2)
	put(r, 1, 4, 6)
	put(r, 2, 0, 1)
	throwAt(r, 0, Reverse, "u")
	run(r, 60)
	if r.Players[1].Effect != Reverse || r.Players[0].Stats.Hits[1] != 1 {
		t.Fatal("should have hit")
	}
	r.Swipe(1, "l", 1)
	run(r, 10)
	at(t, r, 1, 5, 6)
	throwAt(r, 0, Lag, "u") // they stepped aside, so it flies its seven tiles
	run(r, 60)
	if d := r.Duds[Cell{4, 9}]; d.Power != Lag {
		t.Fatalf("no miss on the floor: %v", r.Duds)
	}
	put(r, 0, 4, 8)
	r.Swipe(0, "u", 1)
	run(r, 1)
	if r.Players[0].Effect != Lag || r.Players[0].Stats.OwnGoal != 1 {
		t.Fatal("your own miss should catch you")
	}
}

func TestSafeAfterAHit(t *testing.T) {
	r := flat(2, nil)
	put(r, 0, 4, 2)
	put(r, 1, 4, 4)
	throwAt(r, 0, Reverse, "u")
	run(r, 20)
	throwAt(r, 0, Lag, "u")
	run(r, 60)
	if r.Players[1].Effect != Reverse {
		t.Fatal("effects must not stack")
	}
}

func TestLagHoldsASwipeForHalfASecond(t *testing.T) {
	r := flat(1, nil)
	put(r, 0, 4, 2)
	r.Players[0].Effect, r.Players[0].EffectUntil = Lag, 9999
	r.Swipe(0, "u", 1)
	run(r, 29)
	at(t, r, 0, 4, 2)
	run(r, 1)
	at(t, r, 0, 4, 3)
}

func TestTradeAndWall(t *testing.T) {
	r := flat(2, nil)
	put(r, 0, 4, 2)
	put(r, 1, 4, 6)
	throwAt(r, 0, Trade, "u")
	run(r, 60)
	at(t, r, 0, 4, 6)
	at(t, r, 1, 4, 2)
	run(r, Mischief["normal"].SafeTicks)
	throwAt(r, 1, Block, "u")
	run(r, 60)
	if r.CanEnter(Cell{4, 7}) || r.CanEnter(Cell{3, 7}) || r.CanEnter(Cell{5, 7}) {
		t.Fatal("no wall in front of them")
	}
	run(r, wallTicks)
	if !r.CanEnter(Cell{4, 7}) {
		t.Fatal("the wall should be gone")
	}
}

func TestShove(t *testing.T) {
	r := flat(2, map[Cell]byte{{4, 4}: Gap})
	put(r, 0, 4, 2)
	put(r, 1, 4, 3)
	r.Swipe(0, "u", 1)
	run(r, 1)
	at(t, r, 0, 4, 3)
	if r.Players[1].State != Down {
		t.Fatal("shoved into the gap")
	}
}

func TestGateOpensEightSecondsAfterTheFirst(t *testing.T) {
	r := flat(1, map[Cell]byte{{4, 8}: Gate})
	r.Track.Gates = []int{8}
	put(r, 0, 4, 6)
	r.Swipe(0, "u", 1)
	run(r, 1)
	if r.CanEnter(Cell{4, 8}) {
		t.Fatal("open too early")
	}
	run(r, gateTicks)
	if !r.CanEnter(Cell{4, 8}) {
		t.Fatal("still shut")
	}
}

func TestLeftBehindDropsInBehindTheNextPlayer(t *testing.T) {
	r := flat(2, nil)
	r.Track.Lines = []int{1, 10, 20, 30}
	put(r, 0, 4, 38)
	put(r, 1, 2, 2)
	run(r, downTicks+2)
	if p := r.Players[1].Pos; p.Y != 30 {
		t.Fatalf("dropped in at %v", p)
	}
}

func TestSameSeedSameTrackAndDifferentSeedsDiffer(t *testing.T) {
	if !reflect.DeepEqual(NewTrack(7), NewTrack(7)) {
		t.Fatal("not repeatable")
	}
	if reflect.DeepEqual(NewTrack(7).Rows, NewTrack(8).Rows) {
		t.Fatal("not random")
	}
}

func TestEveryTrackCanBeFinished(t *testing.T) {
	low, high := 999, 0
	for seed := range uint64(3000) {
		tr := NewTrack(seed)
		if !tr.passable() {
			t.Fatalf("seed %d cannot be finished", seed)
		}
		for _, y := range tr.Lines {
			for x := range Cols {
				if tr.Rows[y][x] != Floor {
					t.Fatalf("seed %d: a trap on line %d", seed, y)
				}
			}
		}
		for _, b := range tr.Boxes {
			if tr.At(b) != Floor {
				t.Fatalf("seed %d: box in a %c", seed, tr.At(b))
			}
		}
		low, high = min(low, len(tr.Rows)), max(high, len(tr.Rows))
	}
	t.Logf("%d to %d rows", low, high)
}

type summary struct{ win, spread, throws, hits, falls, swipes, first, close float64 }

// runBots plays whole races and averages them. The first bot has its own skill.
func runBots(t *testing.T, races, n int, skill float64) summary {
	out := make([]summary, races)
	var wg sync.WaitGroup
	slots := make(chan struct{}, runtime.NumCPU())
	for k := range races {
		wg.Add(1)
		slots <- struct{}{}
		go func() {
			defer func() { <-slots; wg.Done() }()
			var ps []*Player
			for i := range n {
				s := 1.0
				if i == 0 {
					s = skill
				}
				ps = append(ps, &Player{Bot: NewBot(s, uint64(k*10+i))})
			}
			r := New(NewTrack(uint64(k)), ps, Mischief["normal"])
			lead80 := -1
			for !r.Over {
				r.Step()
				r.Events = nil
				if o := r.Order(); lead80 < 0 && ps[o[0]].Pos.Y > len(r.Track.Rows)*8/10 {
					lead80 = o[0]
				}
			}
			o := r.Order()
			if ps[o[0]].State != Finished {
				t.Errorf("race %d: nobody finished", k)
				return
			}
			s := &out[k]
			s.win = float64(ps[o[0]].FinishTick) / TicksPerS
			s.spread = float64(r.Tick-ps[o[0]].FinishTick) / TicksPerS
			for _, p := range ps {
				s.throws += float64(p.Stats.Throws) / float64(n)
				s.hits += float64(p.Stats.Landed()) / float64(n)
				s.falls += float64(p.Stats.Falls) / float64(n)
				s.swipes += float64(p.Stats.Swipes) / float64(n)
			}
			if o[0] == 0 {
				s.first = 1
			}
			if o[0] == lead80 {
				s.close = 1
			}
		}()
	}
	wg.Wait()
	var sum summary
	for _, s := range out {
		f := float64(races)
		sum.win += s.win / f
		sum.spread += s.spread / f
		sum.throws += s.throws / f
		sum.hits += s.hits / f
		sum.falls += s.falls / f
		sum.swipes += s.swipes / f
		sum.first += s.first / f
		sum.close += s.close / f
	}
	return sum
}

func TestBotsFinishInAboutFiveMinutes(t *testing.T) {
	races := 60
	if os.Getenv("LONG") != "" {
		races = 400
	}
	for _, c := range []struct {
		n     int
		skill float64
	}{{4, 1}, {4, 1.2}, {2, 1}, {6, 1}} {
		s := runBots(t, races, c.n, c.skill)
		t.Logf("%d players, first one %.1fx: winner %.0f s, last %.0f s later, each: %.0f swipes %.0f throws %.1f hits %.0f falls; first one wins %.0f%%, leader at 80%% wins %.0f%%",
			c.n, c.skill, s.win, s.spread, s.swipes, s.throws, s.hits, s.falls, 100*s.first, 100*s.close)
		if s.win < 180 || s.win > 360 {
			t.Errorf("a race takes %.0f seconds", s.win)
		}
	}
}
