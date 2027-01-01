package race

import (
	"math/rand/v2"
	"sort"
)

const (
	moveTicks    = 8 // the levels use the same
	queueLimit   = 2
	downTicks    = 2 * TicksPerS // from falling to standing again
	blinkTicks   = 5 * TicksPerS // no power can touch you after that
	gateTicks    = 8 * TicksPerS
	lastCall     = 20 * TicksPerS // for everyone else, after the first finish
	wallTicks    = 4 * TicksPerS
	reverseTicks = 3 * TicksPerS
	lagTicks     = 4 * TicksPerS
	lagDelay     = TicksPerS / 2
	flightTicks  = 6 // per tile, a little faster than running
	throwRange   = 7
	leftBehind   = 32 // rows, two screens
	maxTicks     = 10 * 60 * TicksPerS
	holdLimit    = 2
	MaxPlayers   = 6
	gone         = 1 << 30 // a tick that never comes
)

// Rules are what the host can choose. Coming back after a trap is the same in
// all of them.
type Rules struct {
	BoxTicks, SafeTicks int // until a box is back, and how long a hit protects you
	PerBox, PerBoxLast  int // powers in a box, and for whoever is last
}

// Mischief is how rude a race is.
var Mischief = map[string]Rules{
	"polite": {10 * TicksPerS, 6 * TicksPerS, 1, 1},
	"normal": {6 * TicksPerS, 4 * TicksPerS, 1, 2},
	"rude":   {3 * TicksPerS, 5 * TicksPerS / 2, 2, 2},
}

// Dirs maps the letters phones send. Up is towards the finish.
var Dirs = map[string]Cell{"u": {0, 1}, "d": {0, -1}, "l": {-1, 0}, "r": {1, 0}}

const (
	Reverse = "reverse"
	Lag     = "lag"
	Block   = "wall"
	Trade   = "trade"
)

type State int

const (
	Running State = iota
	Down
	Finished
	Absent // an empty place, or somebody who left
)

type Player struct {
	Name   string
	Bot    *Bot
	Pos    Cell
	State  State
	Ack    int  // the last swipe that was dealt with
	Asleep bool // lost the connection. Still in the way
	Points int  // from earlier races. Fewer wins a tie
	Held   []string

	BlinkUntil  int
	Effect      string
	EffectUntil int

	FinishTick int
	Stats      Stats

	safeUntil int
	busyUntil int
	backAt    int
	backTo    Cell
	line      int
	queue     []swipe
}

type Stats struct {
	Swipes  int         `json:"swipes"`
	Falls   int         `json:"falls"`
	Shoves  int         `json:"shoves"`
	Throws  int         `json:"throws"`
	Hits    map[int]int `json:"hits"`     // who you hit, and how often
	OwnGoal int         `json:"own_goal"` // your own misses you stepped on
}

func (s Stats) Landed() (n int) {
	for _, v := range s.Hits {
		n += v
	}
	return
}

type swipe struct {
	dir Cell
	due int
	seq int
}

// Event is something that happened in a tick, for phones to show.
type Event struct {
	K    string `json:"k"`
	I    int    `json:"i"`  // whom it happened to
	By   int    `json:"by"` // who did it, -1 for nobody
	X    int    `json:"x"`
	Y    int    `json:"y"`
	What string `json:"w,omitempty"`
	N    int    `json:"n,omitempty"` // an id, or the tick something ends
	D    string `json:"d,omitempty"`
}

type flying struct {
	id, by, left, next int
	power, dirName     string
	at, dir            Cell
}

// Dud is a throw that missed. It waits on the floor for anyone.
type Dud struct {
	By    int
	Power string
}

type Race struct {
	Track   *Track
	Rules   Rules
	Players []*Player
	Lobby   *Lobby // set in the room before a race
	Tick    int
	Events  []Event
	Over    bool
	EndAt   int // set once somebody has finished

	Walls map[Cell]int // walls people threw, and when they go
	Duds  map[Cell]Dud
	Boxes map[Cell]int // when it can be picked up again
	Gates map[int]int  // row -> tick it opens, once reached

	beams  map[int]Beam
	air    []*flying
	nextID int
	r      *rand.Rand
}

func New(t *Track, players []*Player, rules Rules) *Race {
	rc := &Race{
		Track: t, Rules: rules, Players: players, Walls: map[Cell]int{}, Duds: map[Cell]Dud{},
		Boxes: map[Cell]int{}, Gates: map[int]int{}, beams: map[int]Beam{},
		r: rand.New(rand.NewPCG(t.Seed, 2)),
	}
	for _, b := range t.Beams {
		rc.beams[b.Y] = b
	}
	for _, b := range t.Boxes {
		rc.Boxes[b] = 0
	}
	for _, p := range players {
		p.line = 1
		p.Stats.Hits = map[int]int{}
	}
	rc.lineUp()
	return rc
}

// lineUp puts everyone next to each other in the middle of the first line.
func (r *Race) lineUp() {
	here := r.Order()
	for k, i := range here {
		r.Players[i].Pos = Cell{(Cols-len(here))/2 + k, 1}
	}
}

// Leave takes somebody out of the race. Being finished stays.
func (r *Race) Leave(i int) {
	p := r.Players[i]
	if p.State != Finished && p.State != Absent {
		p.State, p.queue, p.Held, p.Effect = Absent, nil, nil, ""
		r.event(Event{K: "left", I: i, By: -1, X: p.Pos.X, Y: p.Pos.Y})
	}
}

// --- what phones can ask for ---------------------------------------------------

func (r *Race) Swipe(i int, dir string, seq int) {
	p := r.Players[i]
	d, ok := Dirs[dir]
	delay := 0
	if p.Effect == Lag {
		delay = lagDelay
	}
	if !ok || p.State != Running || r.Over || len(p.queue) >= queueLimit+(delay+moveTicks-1)/moveTicks {
		p.Ack = max(p.Ack, seq)
		return
	}
	p.Stats.Swipes++
	p.queue = append(p.queue, swipe{d, r.Tick + delay, seq})
}

func (r *Race) Throw(i, slot int, dir string) {
	p := r.Players[i]
	d, ok := Dirs[dir]
	if !ok || r.Over || p.State != Running || slot < 0 || slot >= len(p.Held) {
		return
	}
	power := p.Held[slot]
	p.Held = append(p.Held[:slot:slot], p.Held[slot+1:]...)
	p.Stats.Throws++
	r.nextID++
	f := &flying{id: r.nextID, by: i, left: throwRange, next: r.Tick + 1, power: power, dirName: dir, at: p.Pos, dir: d}
	r.air = append(r.air, f)
	r.event(Event{K: "throw", I: i, By: i, X: p.Pos.X, Y: p.Pos.Y, What: power, N: f.id, D: dir})
}

// --- the clock -------------------------------------------------------------------

// Step moves the race on by a sixtieth of a second. Read Events after it and
// clear them.
func (r *Race) Step() {
	if r.Over {
		return
	}
	r.Tick++
	for c, until := range r.Walls {
		if r.Tick >= until {
			delete(r.Walls, c)
		}
	}
	for y, at := range r.Gates {
		if r.Tick == at {
			r.event(Event{K: "gate", By: -1, I: -1, Y: y})
		}
	}
	for i, p := range r.Players {
		r.stepPlayer(i, p)
	}
	r.fly()
	if r.Lobby != nil {
		return
	}
	r.pullUp()
	if (r.EndAt > 0 && r.Tick >= r.EndAt) || r.Tick >= maxTicks || r.everyoneIn() {
		r.Over = true
	}
}

func (r *Race) stepPlayer(i int, p *Player) {
	if p.Effect != "" && r.Tick >= p.EffectUntil {
		p.Effect = ""
	}
	if p.State == Down && r.Tick >= p.backAt {
		p.State = Running
		p.Pos = r.freeNear(p.backTo)
		p.BlinkUntil = r.Tick + blinkTicks
		r.event(Event{K: "back", I: i, By: -1, X: p.Pos.X, Y: p.Pos.Y})
	}
	if p.State != Running {
		return
	}
	if b, ok := r.beams[p.Pos.Y]; ok && b.Lit(r.Tick) {
		r.fall(i, "zapped", -1)
		return
	}
	if p.Bot != nil {
		p.Bot.act(r, i)
	}
	if len(p.queue) > 0 && r.Tick >= p.busyUntil && r.Tick >= p.queue[0].due {
		s := p.queue[0]
		p.queue = p.queue[1:]
		p.Ack = max(p.Ack, s.seq)
		r.land(i, p, s.dir)
	}
}

func (r *Race) land(i int, p *Player, d Cell) {
	if p.Effect == Reverse {
		d.X = -d.X
	}
	to := Cell{p.Pos.X + d.X, p.Pos.Y + d.Y}
	if !r.CanEnter(to) || !r.shove(i, to, d) {
		r.event(Event{K: "bonk", I: i, By: -1, X: to.X, Y: to.Y})
		return
	}
	p.busyUntil = r.Tick + moveTicks
	r.move(i, to, "move", -1)
}

// shove makes room at a cell by pushing whoever stands there one further.
// People who blink are not solid, for themselves or for others.
func (r *Race) shove(i int, at, d Cell) bool {
	if r.blinking(i) {
		return true
	}
	j := r.solidAt(at, i)
	if j < 0 {
		return true
	}
	next := Cell{at.X + d.X, at.Y + d.Y}
	if !r.CanEnter(next) || r.solidAt(next, j) >= 0 {
		return false
	}
	r.Players[i].Stats.Shoves++
	r.move(j, next, "shoved", i)
	return true
}

func (r *Race) move(i int, to Cell, kind string, by int) {
	p := r.Players[i]
	from := p.Pos
	p.Pos = to
	r.event(Event{K: kind, I: i, By: by, X: to.X, Y: to.Y})
	if r.Track.At(from) == Cracked {
		r.Track.Rows[from.Y][from.X] = Gap
		r.event(Event{K: "crumble", I: i, By: -1, X: from.X, Y: from.Y})
		for j, q := range r.Players {
			if q.State == Running && q.Pos == from {
				r.fall(j, "fell", i)
			}
		}
	}
	r.arrive(i, by)
}

// arrive applies whatever is underfoot.
func (r *Race) arrive(i, by int) {
	p := r.Players[i]
	switch r.Track.At(p.Pos) {
	case Finish:
		p.State = Finished
		p.FinishTick = r.Tick
		p.queue = nil
		r.event(Event{K: "finish", I: i, By: -1, X: p.Pos.X, Y: p.Pos.Y, N: r.Tick})
		if r.EndAt == 0 {
			r.EndAt = r.Tick + lastCall
		}
		return
	case Gap, Sprung:
		r.fall(i, "fell", by)
		return
	case Door:
		r.tryDoor(i)
	case Trap:
		r.Track.Rows[p.Pos.Y][p.Pos.X] = Sprung
		r.fall(i, "trapdoor", by)
		return
	}
	if b, ok := r.beams[p.Pos.Y]; ok && b.Lit(r.Tick) {
		r.fall(i, "zapped", by)
		return
	}
	for _, y := range r.Track.Lines {
		if y <= p.Pos.Y {
			p.line = y
		}
	}
	for _, y := range r.Track.Gates {
		if _, reached := r.Gates[y]; !reached && p.Pos.Y >= y-2 {
			r.Gates[y] = r.Tick + gateTicks
			r.event(Event{K: "reached", I: i, By: -1, Y: y, N: r.Gates[y]})
		}
	}
	if at, ok := r.Boxes[p.Pos]; ok && r.Tick >= at && len(p.Held) < holdLimit {
		r.pick(i)
	}
	if d, ok := r.Duds[p.Pos]; ok && r.touchable(i) {
		delete(r.Duds, p.Pos)
		r.event(Event{K: "stepped", I: i, By: d.By, X: p.Pos.X, Y: p.Pos.Y, What: d.Power})
		if d.By == i {
			p.Stats.OwnGoal++
		}
		r.hit(i, d.By, d.Power)
	}
}

func (r *Race) fall(i int, why string, by int) {
	p := r.Players[i]
	p.State = Down
	p.Stats.Falls++
	p.queue = nil
	p.Effect = ""
	p.backAt = r.Tick + downTicks
	p.backTo = Cell{p.Pos.X, p.line}
	r.event(Event{K: "fall", I: i, By: by, X: p.Pos.X, Y: p.Pos.Y, What: why})
}

// pullUp drops anyone two screens behind back in, just behind the next player.
func (r *Race) pullUp() {
	order := r.Order()
	for k := len(order) - 1; k > 0; k-- {
		p, ahead := r.Players[order[k]], r.Players[order[k-1]]
		if p.State != Running || ahead.State != Running || ahead.Pos.Y-p.Pos.Y <= leftBehind {
			continue
		}
		p.State = Down
		p.queue = nil
		p.backAt = r.Tick + downTicks
		// The last line behind them that they have already crossed.
		for _, y := range r.Track.Lines {
			if y <= ahead.Pos.Y-3 {
				p.line = max(p.line, y)
			}
		}
		p.backTo = Cell{p.Pos.X, p.line}
		r.event(Event{K: "dropin", I: order[k], By: -1, X: p.Pos.X, Y: p.Pos.Y})
	}
}

// --- powers ------------------------------------------------------------------------

// Players at the back get the powers that hurt most, and two at a time.
func (r *Race) pick(i int) {
	p := r.Players[i]
	r.Boxes[p.Pos] = r.Tick + r.Rules.BoxTicks
	if r.Lobby != nil {
		r.Boxes[p.Pos] = gone
	}
	order := r.Order()
	last := len(order) > 1 && order[len(order)-1] == i
	leads := order[0] == i
	n := r.Rules.PerBox
	if last {
		n = r.Rules.PerBoxLast
	}
	for ; n > 0 && len(p.Held) < holdLimit; n-- {
		from := []string{Reverse, Lag, Block, Trade}
		if leads { // trading places from the front only hurts yourself
			from = []string{Reverse, Block, Lag}
		} else if last {
			from = []string{Trade, Trade, Lag, Reverse, Block}
		}
		p.Held = append(p.Held, from[r.r.IntN(len(from))])
	}
	r.event(Event{K: "pick", I: i, By: -1, X: p.Pos.X, Y: p.Pos.Y, N: r.Boxes[p.Pos]})
	if r.Lobby != nil {
		r.nextBox()
	}
}

func (r *Race) fly() {
	kept := r.air[:0]
	for _, f := range r.air {
		if r.Tick < f.next || r.advance(f) {
			kept = append(kept, f)
		}
	}
	r.air = kept
}

// advance moves a throw one tile. False once it has hit or landed.
func (r *Race) advance(f *flying) bool {
	next := Cell{f.at.X + f.dir.X, f.at.Y + f.dir.Y}
	if f.left == 0 || !r.CanEnter(next) || r.Track.At(next) == Finish {
		r.miss(f)
		return false
	}
	f.at, f.left, f.next = next, f.left-1, r.Tick+flightTicks
	for j := range r.Players {
		if j != f.by && r.Players[j].Pos == f.at && r.touchable(j) {
			r.event(Event{K: "landed", I: j, By: f.by, X: f.at.X, Y: f.at.Y, N: f.id})
			r.hit(j, f.by, f.power)
			return false
		}
	}
	return true
}

func (r *Race) miss(f *flying) {
	r.event(Event{K: "landed", I: -1, By: f.by, X: f.at.X, Y: f.at.Y, N: f.id})
	if f.power == Block {
		r.raise(f.at, f.by)
		return
	}
	if r.Track.At(f.at) == Gap || r.Track.At(f.at) == Sprung {
		return // gone down the hole
	}
	r.Duds[f.at] = Dud{f.by, f.power}
	r.event(Event{K: "dud", I: -1, By: f.by, X: f.at.X, Y: f.at.Y, What: f.power})
}

func (r *Race) hit(i, by int, power string) {
	p := r.Players[i]
	if by != i {
		r.Players[by].Stats.Hits[i]++
	}
	p.safeUntil = r.Tick + r.Rules.SafeTicks
	r.event(Event{K: "hit", I: i, By: by, X: p.Pos.X, Y: p.Pos.Y, What: power})
	switch power {
	case Reverse:
		p.Effect, p.EffectUntil = Reverse, r.Tick+reverseTicks
	case Lag:
		p.Effect, p.EffectUntil = Lag, r.Tick+lagTicks
	case Block:
		r.raise(Cell{p.Pos.X, p.Pos.Y + 1}, by)
	case Trade:
		q := r.Players[by]
		if by == i || q.State != Running {
			return
		}
		p.Pos, q.Pos = q.Pos, p.Pos
		p.queue, q.queue = nil, nil
		r.event(Event{K: "trade", I: i, By: by, X: p.Pos.X, Y: p.Pos.Y})
		r.event(Event{K: "trade", I: by, By: i, X: q.Pos.X, Y: q.Pos.Y})
		r.arrive(i, by)
		r.arrive(by, i)
	}
}

// raise puts up a wall three tiles wide, never on a person.
func (r *Race) raise(at Cell, by int) {
	for dx := -1; dx <= 1; dx++ {
		c := Cell{at.X + dx, at.Y}
		if !r.CanEnter(c) || r.Track.At(c) == Finish || r.Track.At(c) == Gate || r.anyoneAt(c) {
			continue
		}
		r.Walls[c] = r.Tick + wallTicks
		r.event(Event{K: "wall", I: -1, By: by, X: c.X, Y: c.Y, N: r.Walls[c]})
	}
}

// --- questions ---------------------------------------------------------------------

func (r *Race) event(e Event) { r.Events = append(r.Events, e) }

func (r *Race) GateOpen(y int) bool {
	at, reached := r.Gates[y]
	return reached && r.Tick >= at
}

func (r *Race) CanEnter(c Cell) bool {
	switch r.Track.At(c) {
	case Wall:
		return false
	case Gate:
		if !r.GateOpen(c.Y) {
			return false
		}
	}
	_, walled := r.Walls[c]
	return !walled
}

func (r *Race) blinking(i int) bool { return r.Tick < r.Players[i].BlinkUntil }

// touchable is whether a power can do anything to a player now.
func (r *Race) touchable(i int) bool {
	p := r.Players[i]
	return p.State == Running && !r.blinking(i) && r.Tick >= p.safeUntil
}

func (r *Race) solidAt(c Cell, not int) int {
	for j, p := range r.Players {
		if j != not && p.State == Running && p.Pos == c && !r.blinking(j) {
			return j
		}
	}
	return -1
}

func (r *Race) anyoneAt(c Cell) bool {
	for _, p := range r.Players {
		if p.State == Running && p.Pos == c {
			return true
		}
	}
	return false
}

// freeNear finds the closest open tile on a line.
func (r *Race) freeNear(c Cell) Cell {
	for off := 0; off < Cols; off++ {
		for _, x := range []int{c.X - off, c.X + off} {
			at := Cell{x, c.Y}
			if r.Track.At(at) == Floor && r.CanEnter(at) && !r.anyoneAt(at) {
				return at
			}
		}
	}
	return c
}

func (r *Race) everyoneIn() bool {
	for _, p := range r.Players {
		if p.State != Finished && p.State != Absent {
			return false
		}
	}
	return true
}

// Order lists players from first to last: who finished, then who is highest.
// Whoever left is not in it. Two who finish in the same step: fewer points wins.
func (r *Race) Order() []int {
	out := make([]int, 0, len(r.Players))
	for i, p := range r.Players {
		if p.State != Absent {
			out = append(out, i)
		}
	}
	sort.SliceStable(out, func(a, b int) bool {
		p, q := r.Players[out[a]], r.Players[out[b]]
		if (p.State == Finished) != (q.State == Finished) {
			return p.State == Finished
		}
		if p.State == Finished {
			if p.FinishTick == q.FinishTick {
				return p.Points < q.Points
			}
			return p.FinishTick < q.FinishTick
		}
		return p.Pos.Y > q.Pos.Y
	})
	return out
}
