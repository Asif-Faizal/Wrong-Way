package race

import "math/rand/v2"

// Bot plays like a decent person: about two swipes a second, a few mistakes,
// and no manners.
type Bot struct {
	Skill float64 // 1 is two swipes a second
	next  int
	r     *rand.Rand
}

func NewBot(skill float64, seed uint64) *Bot {
	return &Bot{Skill: skill, r: rand.New(rand.NewPCG(seed, 3))}
}

func (b *Bot) act(r *Race, i int) {
	p := r.Players[i]
	if r.Tick < b.next || len(p.queue) > 0 {
		return
	}
	b.next = r.Tick + int(TicksPerS/2/b.Skill*(0.6+0.8*b.r.Float64()))
	if r.Lobby != nil {
		b.loiter(r, i)
		return
	}
	if len(p.Held) > 0 && b.r.Float64() < 0.35 {
		if d := b.aim(r, i); d != "" {
			r.Throw(i, b.r.IntN(len(p.Held)), d)
			b.next += TicksPerS / 2
			return
		}
	}
	d := b.way(r, i)
	if b.r.Float64() < 0.04 {
		d = []string{"u", "l", "r"}[b.r.IntN(3)]
	}
	if d != "" {
		r.Swipe(i, d, 0)
	}
}

// aim finds somebody in line, with nothing in between.
func (b *Bot) aim(r *Race, i int) string {
	for _, name := range []string{"u", "l", "r", "d"} {
		d := Dirs[name]
		c := r.Players[i].Pos
		for range throwRange {
			c = Cell{c.X + d.X, c.Y + d.Y}
			if !r.CanEnter(c) {
				break
			}
			if j := r.solidAt(c, i); j >= 0 && r.touchable(j) {
				return name
			}
		}
	}
	return ""
}

// way is the first step of a short path upwards, or nothing to stand still.
func (b *Bot) way(r *Race, i int) string {
	p := r.Players[i]
	goal := p.Pos.Y + 7
	type node struct {
		c     Cell
		first string
		far   int
	}
	seen := map[Cell]bool{p.Pos: true}
	todo := []node{{p.Pos, "", 0}}
	best := todo[0]
	for len(todo) > 0 {
		n := todo[0]
		todo = todo[1:]
		if at, ok := r.Boxes[n.c]; ok && r.Tick >= at && len(p.Held) < holdLimit && n.c.Y >= p.Pos.Y && n.first != "" {
			best = n // a detour worth taking
			break
		}
		if n.c.Y > best.c.Y {
			best = n
		}
		if n.c.Y >= goal || r.Track.At(n.c) == Finish {
			best = n
			break
		}
		for _, name := range []string{"u", "l", "r", "d"} {
			d := Dirs[name]
			c := Cell{n.c.X + d.X, n.c.Y + d.Y}
			if seen[c] || c.Y < p.Pos.Y-3 || !r.CanEnter(c) {
				continue
			}
			switch r.Track.At(c) {
			case Gap, Sprung, Trap:
				continue
			}
			seen[c] = true
			first := n.first
			if first == "" {
				first = name
			}
			todo = append(todo, node{c, first, n.far + 1})
		}
	}
	if best.first == "" {
		return ""
	}
	to := Cell{p.Pos.X + Dirs[best.first].X, p.Pos.Y + Dirs[best.first].Y}
	if beam, ok := r.beams[to.Y]; ok && to.Y != p.Pos.Y && beam.Until(r.Tick) < 50 {
		return "" // wait for it
	}
	if p.Effect == Reverse && b.r.Float64() < 0.5 { // half the time it remembers
		switch best.first {
		case "l":
			return "r"
		case "r":
			return "l"
		}
	}
	return best.first
}

// loiter is what bots do in the lobby: a step now and then, away from the doors
// and the hole.
func (b *Bot) loiter(r *Race, i int) {
	b.next = r.Tick + TicksPerS + b.r.IntN(3*TicksPerS)
	name := []string{"u", "l", "r", "d"}[b.r.IntN(4)]
	p := r.Players[i]
	to := Cell{p.Pos.X + Dirs[name].X, p.Pos.Y + Dirs[name].Y}
	if r.Track.At(to) == Floor && r.CanEnter(to) && !r.anyoneAt(to) {
		r.Swipe(i, name, 0)
	}
}
