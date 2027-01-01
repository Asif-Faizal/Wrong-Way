// Package race holds the rules of a multiplayer race. It knows nothing about
// sockets or rooms: feed it swipes and throws, call Tick 60 times a second.
package race

import "math/rand/v2"

const (
	Cols       = 9
	TicksPerS  = 60
	arenaRows  = 5 // open floor in front of a shut door
	startRows  = 4
	finishRows = 3
	rowsPerBox = 12

	// TrackVersion goes up with any change that makes a seed give another track.
	TrackVersion = 1
)

// Tiles use the letters of the level files.
const (
	Floor   = '.'
	Wall    = '#'
	Gap     = '_'
	Cracked = 'C'
	Trap    = 'T' // a trapdoor nobody has stepped on yet
	Sprung  = 'O' // one that has opened. It stays open
	Gate    = 'G' // part of a shut door
	Finish  = 'X'
	Door    = 'D' // of the lobby. One of the two is real
	Sign    = 'S' // what is left of the other one
)

type Cell struct{ X, Y int }

// Beam is a laser across a whole row.
type Beam struct {
	Y      int `json:"y"`
	Every  int `json:"every"`
	On     int `json:"on"`
	Offset int `json:"offset"`
}

func (b Beam) clock(tick int) int { return ((tick-b.Offset)%b.Every + b.Every) % b.Every }
func (b Beam) Lit(tick int) bool  { return b.clock(tick) < b.On }

// Until is how many ticks are left before it fires, 0 while it is on.
func (b Beam) Until(tick int) int {
	if b.Lit(tick) {
		return 0
	}
	return b.Every - b.clock(tick)
}

// Track is one race course. Row 0 is the start, and rows count upwards.
type Track struct {
	Seed  uint64
	Rows  [][]byte
	Beams []Beam
	Boxes []Cell
	Lines []int // rows you come back to after a fall
	Gates []int // rows with a shut door
}

func (t *Track) At(c Cell) byte {
	if c.X < 0 || c.X >= Cols || c.Y < 0 || c.Y >= len(t.Rows) {
		return Wall
	}
	return t.Rows[c.Y][c.X]
}

// The six stretches of the plan: how many rows, and what can turn up in them.
var stretches = []struct {
	rows   int
	pieces []piece
}{
	{52, []piece{wallRow, scatter, gaps, wallRow}},
	{52, []piece{cracks, trapdoors, gaps, scatter}},
	{52, []piece{laser, wallRow, cracks, laser}},
	{52, []piece{laser, bridge, trapdoors, lasers}},
	{32, []piece{bridge, cracks, lasers, trapdoors}},
	{16, []piece{lasers, cracks, bridge, trapdoors}},
}

// NewTrack makes a random track that can always be finished, even after every
// cracked tile and trapdoor on it is gone.
func NewTrack(seed uint64) *Track {
	r := rand.New(rand.NewPCG(seed, 1))
	for {
		if t := build(r); t.passable() {
			t.Seed = seed
			return t
		}
	}
}

type builder struct {
	*Track
	r       *rand.Rand
	nextBox int
}

type piece func(b *builder)

func build(r *rand.Rand) *Track {
	b := &builder{Track: &Track{}, r: r, nextBox: 12}
	for range startRows {
		b.add(row(Floor))
	}
	b.Lines = append(b.Lines, 1)
	for i, s := range stretches {
		end := len(b.Rows) + s.rows
		last := -1
		for len(b.Rows) < end {
			b.breather()
			k := r.IntN(len(s.pieces))
			if k == last {
				k = (k + 1) % len(s.pieces)
			}
			last = k
			s.pieces[k](b)
		}
		if i == len(stretches)-1 {
			break
		}
		b.line()
		for range arenaRows {
			b.add(row(Floor))
		}
		b.boxes(len(b.Rows) - 3)
		gate := row(Wall)
		for x := 3; x <= 5; x++ {
			gate[x] = Gate
		}
		b.Gates = append(b.Gates, len(b.Rows))
		b.add(gate)
		b.line()
	}
	for range finishRows - 1 {
		b.add(row(Floor))
	}
	b.add(row(Finish))
	return b.Track
}

func row(tile byte) []byte {
	out := make([]byte, Cols)
	for i := range out {
		out[i] = tile
	}
	return out
}

func (b *builder) add(r []byte) { b.Rows = append(b.Rows, r) }

func (b *builder) line() {
	b.Lines = append(b.Lines, len(b.Rows))
	b.add(row(Floor))
}

// breather is open floor between two pieces. Lines and boxes only go here, so
// nobody comes back into a trap.
func (b *builder) breather() {
	y := len(b.Rows)
	if y-b.Lines[len(b.Lines)-1] >= 7 {
		b.line()
	} else {
		b.add(row(Floor))
	}
	if y >= b.nextBox {
		b.boxes(y)
	}
}

func (b *builder) boxes(y int) {
	for _, x := range b.r.Perm(Cols)[:4] {
		b.Boxes = append(b.Boxes, Cell{x, y})
	}
	b.nextBox = y + rowsPerBox
}

func wallRow(b *builder) {
	out := row(Wall)
	for _, x := range b.r.Perm(Cols)[:2+b.r.IntN(2)] {
		out[x] = Floor
	}
	b.add(out)
}

func (b *builder) sprinkle(tile byte, chance float64) {
	out := row(Floor)
	for x := range out {
		if b.r.Float64() < chance {
			out[x] = tile
		}
	}
	b.add(out)
}

func scatter(b *builder) {
	for range 3 {
		b.sprinkle(Wall, 0.35)
	}
}

func gaps(b *builder) {
	for range 1 + b.r.IntN(2) {
		b.sprinkle(Gap, 0.5)
	}
}

func trapdoors(b *builder) {
	for range 2 {
		b.sprinkle(Trap, 0.4)
	}
}

// cracks leave one sure way through, which wanders.
func cracks(b *builder) { b.path(Cracked, 2+b.r.IntN(2)) }
func bridge(b *builder) { b.path(Gap, 3+b.r.IntN(2)) }

func (b *builder) path(around byte, rows int) {
	x := 1 + b.r.IntN(Cols-2)
	for range rows {
		out := row(around)
		out[x] = Floor
		step := x + b.r.IntN(3) - 1
		if step < 0 || step >= Cols {
			step = x
		}
		out[step] = Floor
		x = step
		b.add(out)
	}
}

func laser(b *builder) {
	b.Beams = append(b.Beams, Beam{Y: len(b.Rows), Every: 240, On: 60, Offset: b.r.IntN(240)})
	b.sprinkle(Wall, 0.15)
}

func lasers(b *builder) {
	laser(b)
	b.add(row(Floor))
	laser(b)
}

// passable walks from the start to the finish on floor that never goes away.
func (t *Track) passable() bool {
	seen := map[Cell]bool{}
	todo := []Cell{{Cols / 2, 0}}
	for len(todo) > 0 {
		c := todo[len(todo)-1]
		todo = todo[:len(todo)-1]
		if seen[c] {
			continue
		}
		seen[c] = true
		switch t.At(c) {
		case Finish:
			return true
		case Floor, Gate:
			for _, d := range Dirs {
				todo = append(todo, Cell{c.X + d.X, c.Y + d.Y})
			}
		}
	}
	return false
}
