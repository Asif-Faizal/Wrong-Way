package race

import "math/rand/v2"

// The room everyone waits in. It is a race that goes nowhere: the same steps,
// shoves and throws, a hole to push each other into, and two doors.
var lobbyRows = []string{ // the top row first
	"DDD###DDD",
	"DDD#.#DDD",
	".........",
	".........",
	"....__...",
	"..#......",
	"......#..",
	".........",
	".........",
	".........",
}

const nextBoxTicks = 8 * TicksPerS

// Lobby is what a waiting room has and a race does not.
type Lobby struct {
	real  int  // 0 the left door, 1 the right one
	known bool // the other one has folded
}

func side(c Cell) int {
	if c.X < Cols/2 {
		return 0
	}
	return 1
}

// NewLobby makes a waiting room. Players go in with Enter.
func NewLobby(seed uint64, players []*Player) *Race {
	t := &Track{Seed: seed, Lines: []int{1}}
	for i := len(lobbyRows) - 1; i >= 0; i-- {
		t.Rows = append(t.Rows, []byte(lobbyRows[i]))
	}
	r := New(t, players, Mischief["normal"])
	r.Lobby = &Lobby{real: rand.New(rand.NewPCG(seed, 4)).IntN(2)}
	r.nextBox()
	return r
}

// nextBox puts the one box somewhere else, a little later.
func (r *Race) nextBox() {
	for {
		c := Cell{r.r.IntN(Cols), 2 + r.r.IntN(len(r.Track.Rows)-4)}
		if _, was := r.Boxes[c]; r.Track.At(c) == Floor && !was {
			clear(r.Boxes)
			r.Boxes[c] = r.Tick + nextBoxTicks
			r.event(Event{K: "box", I: -1, By: -1, X: c.X, Y: c.Y, N: r.Boxes[c]})
			return
		}
	}
}

// Enter puts somebody new into an empty place of the lobby.
func (r *Race) Enter(i int, p *Player) {
	p.line, p.Stats.Hits = 1, map[int]int{}
	r.Players[i] = p
	p.State = Absent // not in their own way
	p.Pos = r.freeNear(Cell{Cols / 2, 1})
	p.State = Running
	r.event(Event{K: "enter", I: i, By: -1, X: p.Pos.X, Y: p.Pos.Y})
}

func (r *Race) tryDoor(i int) {
	p := r.Players[i]
	if r.Lobby == nil || side(p.Pos) == r.Lobby.real {
		return
	}
	r.Lobby.known = true
	for y, row := range r.Track.Rows {
		for x := range row {
			if c := (Cell{x, y}); row[x] == Door && side(c) != r.Lobby.real {
				row[x] = Sign
			}
		}
	}
	r.event(Event{K: "fold", I: i, By: -1, X: p.Pos.X, Y: p.Pos.Y})
}

// Ready is whether somebody stands at the real door.
func (r *Race) Ready(i int) bool {
	p := r.Players[i]
	return r.Lobby != nil && p.State == Running && !p.Asleep && r.Track.At(p.Pos) == Door && side(p.Pos) == r.Lobby.real
}

// ToDoor is the shortcut for "again": straight to the real door.
func (r *Race) ToDoor(i int) {
	p := r.Players[i]
	if r.Lobby == nil || p.State != Running || r.Ready(i) {
		return
	}
	for y := len(r.Track.Rows) - 1; y >= 0; y-- {
		for x, tile := range r.Track.Rows[y] {
			if c := (Cell{x, y}); tile == Door && side(c) == r.Lobby.real && r.CanEnter(c) && !r.anyoneAt(c) {
				p.Pos, p.queue = c, nil
				r.event(Event{K: "back", I: i, By: -1, X: x, Y: y})
				return
			}
		}
	}
}
