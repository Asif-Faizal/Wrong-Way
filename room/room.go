// Package room runs one lobby and its races. Each room is a single goroutine
// that owns all of its state, so there are no locks, and one broken room cannot
// touch another.
package room

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"math/rand/v2"
	"regexp"
	"runtime/debug"
	"sync/atomic"
	"time"

	"github.com/Asif-Faizal/wrong-way/server/race"
	"github.com/Asif-Faizal/wrong-way/server/store"
)

const (
	// Version of the messages. A phone with another one is told to update.
	Version = 2

	countFrom  = 3 * time.Second
	getSet     = 2 * time.Second // on the track, before the first step
	awayLimit  = 30 * time.Second
	lobbyAway  = 3 * time.Minute // sending an invite takes a while, and holds nobody up
	emptyLimit = 5 * time.Minute
	slowLimit  = 30 * time.Second // then the host may start without the slow one
	sayEvery   = 1500 * time.Millisecond
	sendEvery  = race.TicksPerS / 20
	seats      = race.MaxPlayers
	winsAt     = 30
	saysLimit  = 8 // the lines themselves are in the game
)

var points = [seats]int{10, 7, 5, 3, 2, 1}

const (
	whyFull    = "this room is full."
	whyKicked  = "the host removed you."
	whyBroken  = "we broke it. nobody loses."
	whyClosing = "we are changing something. make a new room in a minute."
	whyElse    = "you came in on another phone."
)

// Conn is one phone. Send must not block: a phone that cannot keep up is
// dropped, and may come back.
type Conn interface {
	Send([]byte)
	Close()
}

// In is a message from a phone.
type In struct {
	T        string `json:"t"`
	V        int    `json:"v"`
	Ticket   string `json:"ticket"`
	N        int    `json:"n"`
	Dir      string `json:"d"`
	Seq      int    `json:"q"`
	Slot     int    `json:"s"`
	Seat     int    `json:"i"`
	Mischief string `json:"mischief"`
	At       int64  `json:"at"`
	Look     Look   `json:"look"`
}

// Player is who a ticket says is at the door.
type Player struct {
	ID, Name string
	Look     Look
}

// Look is what a player wears: slot to id. Only the phones know what the ids
// mean, and each leaves out what it does not know.
type Look map[string]string

const maxSlots = 12

var lookWord = regexp.MustCompile(`^[a-z0-9_]{1,24}$`)

// clean keeps the entries that could be real, so nobody can use a look to send
// something else to the others.
func (l Look) clean() Look {
	out := Look{}
	if len(l) > maxSlots {
		return out
	}
	for slot, id := range l {
		if lookWord.MatchString(slot) && lookWord.MatchString(id) {
			out[slot] = id
		}
	}
	return out
}

type member struct {
	id, name string // a bot has no id
	conn     Conn
	bot      bool
	look     Look
	seat     int // -1 while waiting for the next lobby
	left     time.Time
	said     time.Time
}

// racer is who was in a race, even if they have left the room since.
type racer struct {
	id, name string
	bot      bool
}

type envelope struct {
	conn  Conn
	in    In
	join  *Player
	gone  bool
	drain bool
}

// Info is what others may know about a room.
type Info struct {
	Host   string
	People []string
	Full   bool
}

// Stats are shared by all rooms of a server.
type Stats struct {
	Steps, Late, Sent, Races, Dropped atomic.Int64
	Rooms, People                     atomic.Int64
	Worst                             atomic.Int64 // nanoseconds, since it was last read
}

type Config struct {
	Code, Link string
	Save       func(store.Match) // must not block
	Info       func(Info)        // must not block
	Closed     func()
	Stats      *Stats
}

type Room struct {
	Config
	inbox chan envelope
	done  chan struct{}

	members  []*member // in the order they came. The first person is the host
	score    map[string]int
	kicked   map[string]bool
	mischief string
	state    string // lobby, count or race
	world    *race.Race
	racers   [seats]racer
	matchID  string
	began    time.Time // when the race was drawn up

	started time.Time // step 0 of the world
	stepped int
	shown   int
	last    []byte // what was sent last, without the step
	lastAt  int
	pending []race.Event

	count    time.Time
	forced   bool
	waiting  time.Time // since when somebody is ready and somebody is not
	raceNo   int
	results  *results
	empty    time.Time
	draining bool
}

func New(c Config) *Room {
	if c.Stats == nil {
		c.Stats = &Stats{}
	}
	r := &Room{Config: c, inbox: make(chan envelope, 256), done: make(chan struct{}),
		score: map[string]int{}, kicked: map[string]bool{}, mischief: "normal", empty: time.Now()}
	r.openLobby(time.Now())
	c.Stats.Rooms.Add(1)
	go r.run()
	return r
}

// Join brings a phone in. False if the room has just closed.
func (r *Room) Join(c Conn, p Player) bool { return r.send(envelope{conn: c, join: &p}) }
func (r *Room) Tell(c Conn, in In) bool    { return r.send(envelope{conn: c, in: in}) }
func (r *Room) Gone(c Conn)                { r.send(envelope{conn: c, gone: true}) }

// Drain asks the room to close as soon as no race is running.
func (r *Room) Drain() { r.send(envelope{drain: true}) }

func (r *Room) send(e envelope) bool {
	select {
	case <-r.done:
		return false
	default:
	}
	select {
	case r.inbox <- e:
		return true
	case <-r.done:
		return false
	}
}

func (r *Room) run() {
	defer func() {
		if err := recover(); err != nil {
			slog.Error("a room broke", "room", r.Code, "err", err, "stack", string(debug.Stack()))
			r.closeAll(whyBroken)
		}
		close(r.done)
		r.Stats.Rooms.Add(-1)
		r.Closed()
		for { // phones that knocked while we closed
			select {
			case e := <-r.inbox:
				if e.conn != nil && !e.gone {
					no(e.conn, whyBroken)
				}
			default:
				return
			}
		}
	}()
	timer := time.NewTimer(0)
	defer timer.Stop()
	for {
		select {
		case e := <-r.inbox:
			switch {
			case e.drain:
				r.draining = true
			case e.gone:
				r.drop(e.conn)
			case e.join != nil:
				r.join(e.conn, *e.join)
			default:
				r.handle(e.conn, e.in)
			}
		case <-timer.C:
			if !r.step(time.Now()) {
				return
			}
			timer.Reset(time.Until(r.due(r.stepped + 1)))
		}
	}
}

func (r *Room) due(step int) time.Time {
	return r.started.Add(time.Duration(step) * time.Second / race.TicksPerS)
}

func (r *Room) step(now time.Time) bool {
	// By the clock, so a late timer does not slow anything down.
	for ; !r.world.Over && !now.Before(r.due(r.stepped+1)); r.stepped++ {
		late := now.Sub(r.due(r.stepped + 1))
		r.Stats.Steps.Add(1)
		if late > time.Second/race.TicksPerS {
			r.Stats.Late.Add(1)
		}
		if late > time.Duration(r.Stats.Worst.Load()) {
			r.Stats.Worst.Store(int64(late))
		}
		r.world.Step()
	}
	if r.state == "race" && r.stepped == 0 {
		if left := int(time.Until(r.started).Seconds() + 0.999); left != r.shown {
			r.shown = left
			r.all(map[string]any{"t": "count", "n": left})
		}
	}
	r.snapshot(false)
	r.dropSleepers(now)
	switch r.state {
	case "lobby", "count":
		if r.draining {
			r.closeAll(whyClosing)
			return false
		}
		r.watchDoor(now)
	case "race":
		if r.world.Over || r.deserted() {
			r.finish(now)
		}
	}
	for _, m := range r.members {
		if m.conn != nil {
			r.empty = now
		}
	}
	return now.Sub(r.empty) < emptyLimit
}

func (r *Room) closeAll(why string) {
	for _, m := range r.members {
		if m.conn != nil {
			no(m.conn, why)
		}
	}
}

// --- who is here --------------------------------------------------------------------

func (r *Room) find(c Conn) *member {
	for _, m := range r.members {
		if m.conn == c && !m.bot {
			return m
		}
	}
	return nil
}

func (r *Room) at(seat int) *member {
	for _, m := range r.members {
		if m.seat == seat && seat >= 0 {
			return m
		}
	}
	return nil
}

func (r *Room) host() *member {
	for _, m := range r.members {
		if !m.bot && m.conn != nil {
			return m
		}
	}
	return nil
}

// playing is the member's place in the race or lobby that is on now, or -1.
func (r *Room) playing(m *member) int {
	if m.seat >= 0 && (r.state != "race" || r.racers[m.seat].id == m.id) {
		return m.seat
	}
	return -1
}

func (r *Room) people() (n int) {
	for _, m := range r.members {
		if !m.bot {
			n++
		}
	}
	return
}

func (r *Room) join(c Conn, p Player) {
	if r.kicked[p.ID] {
		no(c, whyKicked)
		return
	}
	var m *member
	for _, x := range r.members {
		if !x.bot && x.id == p.ID {
			m = x
		}
	}
	if m == nil {
		if r.people() >= seats {
			no(c, whyFull)
			return
		}
		m = &member{id: p.ID, name: r.freeName(p.Name), seat: -1}
		r.members = append(r.members, m)
	} else if m.conn != nil && m.conn != c {
		no(m.conn, whyElse)
	}
	m.conn = c
	m.look = p.Look.clean()
	if r.state != "race" {
		r.seat(m)
	}
	if i := r.playing(m); i >= 0 {
		r.world.Players[i].Asleep = false
	}
	r.tellAll()
	r.show(m)
}

// seat gives a member a place in the lobby, a bot's if there is no other.
func (r *Room) seat(m *member) {
	if m.seat >= 0 {
		return
	}
	if len(r.members) > seats {
		r.dropBot()
	}
	for i := range seats {
		if r.at(i) == nil {
			m.seat = i
			p := &race.Player{Name: m.name, Asleep: !m.bot && m.conn == nil}
			if m.bot {
				p.Bot = race.NewBot(1, rand.Uint64())
			}
			r.world.Enter(i, p)
			return
		}
	}
}

func (r *Room) freeName(name string) string {
	out := name
	for n := 2; r.taken(out); n++ {
		out = name + " " + string(rune('0'+n))
	}
	return out
}

func (r *Room) taken(name string) bool {
	for _, m := range r.members {
		if m.name == name {
			return true
		}
	}
	return false
}

// drop is a lost connection: they fall asleep where they stand.
func (r *Room) drop(c Conn) {
	if m := r.find(c); m != nil {
		m.conn, m.left = nil, time.Now()
		if i := r.playing(m); i >= 0 {
			r.world.Players[i].Asleep = true
		}
		r.tellAll()
	}
}

func (r *Room) dropSleepers(now time.Time) {
	limit := lobbyAway
	if r.state == "race" {
		limit = awayLimit
	}
	for i := len(r.members) - 1; i >= 0; i-- {
		if m := r.members[i]; !m.bot && m.conn == nil && now.Sub(m.left) > limit {
			r.remove(m)
		}
	}
}

func (r *Room) remove(m *member) {
	if i := r.playing(m); i >= 0 {
		r.world.Leave(i)
	}
	for i, x := range r.members {
		if x == m {
			r.members = append(r.members[:i:i], r.members[i+1:]...)
			break
		}
	}
	r.tellAll()
}

func (r *Room) bots(n int) {
	if n < 0 {
		r.dropBot()
	} else if len(r.members) < seats {
		for _, name := range []string{"gary", "linda", "steve", "brenda", "keith", "sharon"} {
			if !r.taken(name) {
				m := &member{name: name, bot: true, seat: -1}
				r.members = append(r.members, m)
				r.seat(m)
				return
			}
		}
	}
}

func (r *Room) dropBot() {
	for i := len(r.members) - 1; i >= 0; i-- {
		if r.members[i].bot {
			r.remove(r.members[i])
			return
		}
	}
}

// --- what phones can ask for ----------------------------------------------------------

func (r *Room) handle(c Conn, in In) {
	m := r.find(c)
	if m == nil {
		return
	}
	i := r.playing(m)
	switch in.T {
	case "swipe":
		if i < 0 {
			return
		}
		if r.state == "race" && r.stepped == 0 { // on the line, still counting
			p := r.world.Players[i]
			p.Ack = max(p.Ack, in.Seq)
			return
		}
		r.world.Swipe(i, in.Dir, in.Seq)
	case "throw":
		if i >= 0 && r.stepped > 0 {
			r.world.Throw(i, in.Slot, in.Dir)
		}
	case "say":
		if now := time.Now(); m.seat >= 0 && in.N >= 0 && in.N < saysLimit && now.Sub(m.said) >= sayEvery {
			m.said = now
			r.all(map[string]any{"t": "say", "i": m.seat, "n": in.N})
		}
	case "again":
		if i >= 0 && r.state != "race" {
			r.world.ToDoor(i)
		}
	case "leave":
		r.remove(m)
		c.Close()
	case "ping":
		c.Send(pack(map[string]any{"t": "pong", "at": in.At}))
	case "mischief", "bot", "kick", "go":
		if m == r.host() && r.state != "race" {
			r.hostSays(in)
		}
	}
}

func (r *Room) hostSays(in In) {
	switch in.T {
	case "mischief":
		if _, ok := race.Mischief[in.Mischief]; ok {
			r.mischief = in.Mischief
		}
	case "bot":
		r.bots(in.N)
	case "kick":
		if m := r.at(in.Seat); m != nil && m != r.host() {
			if m.bot {
				r.remove(m)
				return
			}
			r.kicked[m.id] = true
			c := m.conn
			r.remove(m)
			if c != nil {
				no(c, whyKicked)
			}
		}
	case "go":
		if r.canForce(time.Now()) && r.state == "lobby" {
			r.forced = true
			r.startCount()
		}
	}
	r.tellAll()
}

// --- from the lobby to the race and back ------------------------------------------------

func (r *Room) openLobby(now time.Time) {
	r.state, r.started, r.stepped, r.last, r.lastAt = "lobby", now, 0, nil, 0
	r.waiting, r.forced, r.pending = time.Time{}, false, nil
	ps := make([]*race.Player, seats)
	for i := range ps {
		ps[i] = &race.Player{State: race.Absent}
	}
	r.world = race.NewLobby(rand.Uint64(), ps)
	for len(r.members) > seats {
		r.dropBot()
	}
	for _, m := range r.members {
		m.seat = -1
	}
	for _, m := range r.members {
		r.seat(m)
	}
}

// ready counts who stands at the real door, and who is awake but does not.
func (r *Room) ready() (yes, no, bots int) {
	for _, m := range r.members {
		switch {
		case m.bot:
			bots++
		case m.conn == nil || m.seat < 0:
		case r.world.Ready(m.seat):
			yes++
		default:
			no++
		}
	}
	return
}

func (r *Room) canForce(now time.Time) bool {
	yes, _, bots := r.ready()
	return yes > 0 && yes+bots >= 2 && !r.waiting.IsZero() && now.Sub(r.waiting) >= slowLimit
}

func (r *Room) startCount() {
	r.state, r.count, r.shown = "count", time.Now().Add(countFrom), -1
}

func (r *Room) watchDoor(now time.Time) {
	yes, no, bots := r.ready()
	all := yes > 0 && no == 0 && yes+bots >= 2
	if yes == 0 {
		r.waiting = time.Time{}
	} else if r.waiting.IsZero() {
		r.waiting = now
	}
	switch {
	case r.state == "lobby" && all:
		r.startCount()
		r.tellAll()
	case r.state == "count" && !all && (!r.forced || yes+bots < 2 || yes == 0):
		r.state, r.forced = "lobby", false
		r.all(map[string]any{"t": "count", "n": -1})
		r.tellAll()
	case r.state == "count":
		if left := int(r.count.Sub(now).Seconds() + 0.999); left != r.shown {
			r.shown = left
			r.all(map[string]any{"t": "count", "n": left})
		}
		if !now.Before(r.count) {
			r.startRace(now)
		}
	}
}

func (r *Room) startRace(now time.Time) {
	seed := rand.Uint64()
	ps := make([]*race.Player, seats)
	r.racers = [seats]racer{}
	for i := range ps {
		ps[i] = &race.Player{State: race.Absent}
		m := r.at(i)
		if m == nil || !(m.bot || r.world.Ready(i)) {
			continue
		}
		ps[i] = &race.Player{Name: m.name, Points: r.score[m.key()]}
		if m.bot {
			ps[i].Bot = race.NewBot(0.85+0.3*rand.Float64(), seed+uint64(i))
		}
		r.racers[i] = racer{m.id, m.name, m.bot}
	}
	r.world = race.New(race.NewTrack(seed), ps, race.Mischief[r.mischief])
	r.matchID, r.began = store.NewMatchID(), now
	r.state, r.started, r.stepped, r.shown, r.last, r.lastAt, r.pending = "race", now.Add(getSet), 0, -1, nil, 0, nil
	r.raceNo++
	r.results = nil
	r.Stats.Races.Add(1)
	r.tellAll()
	for _, m := range r.members {
		r.show(m)
	}
}

func (m *member) key() string {
	if m.bot {
		return "bot " + m.name
	}
	return m.id
}

func (x racer) key() string { return (&member{id: x.id, name: x.name, bot: x.bot}).key() }

// deserted is a race with one player left, or only bots.
func (r *Room) deserted() bool {
	left, people := 0, 0
	for i, p := range r.world.Players {
		if p.State != race.Absent {
			left++
			if !r.racers[i].bot {
				people++
			}
		}
	}
	return left < 2 || people == 0
}

type line struct {
	Seat    int         `json:"seat"`
	ID      string      `json:"id"`
	Name    string      `json:"name"`
	Bot     bool        `json:"bot"`
	Seconds float64     `json:"seconds"` // 0 if they never got there
	Got     int         `json:"got"`     // points for this race
	Points  int         `json:"points"`
	Hits    map[int]int `json:"hits"` // by seat
	Missed  int         `json:"missed"`
	race.Stats
}

type results struct {
	Lines   []line `json:"lines"`
	Evening string `json:"evening"` // who won the evening with this race
}

func (r *Room) finish(now time.Time) {
	if r.deserted() {
		r.results = nil
		r.all(map[string]any{"t": "note", "say": "everyone else left. this one does not count."})
	} else {
		r.receipts(now)
	}
	r.openLobby(now)
	r.tellAll()
	for _, m := range r.members {
		r.show(m)
	}
}

func (r *Room) receipts(now time.Time) {
	order := r.world.Order()
	place := map[int]int{}
	for k, i := range order {
		place[i] = k + 1
	}
	out := &results{}
	save := store.Match{ID: r.matchID, Started: r.began, Ended: now, Seed: r.world.Track.Seed, Version: race.TrackVersion,
		Mischief: r.mischief, Racers: len(order)}
	type receipt struct {
		By, On, N int
	}
	who := []receipt{}
	for k, i := range order {
		p, x := r.world.Players[i], r.racers[i]
		l := line{Seat: i, ID: x.id, Name: x.name, Bot: x.bot, Got: points[k], Hits: p.Stats.Hits, Missed: max(0, p.Stats.Throws-p.Stats.Landed()), Stats: p.Stats}
		var ms *int
		if p.State == race.Finished {
			l.Seconds = float64(p.FinishTick) / race.TicksPerS
			t := p.FinishTick * 1000 / race.TicksPerS
			ms = &t
		}
		r.score[x.key()] += l.Got
		l.Points = r.score[x.key()]
		out.Lines = append(out.Lines, l)
		hits := map[string]int{}
		for j, n := range p.Stats.Hits {
			if place[j] > 0 {
				who = append(who, receipt{k + 1, place[j], n})
			}
			if id := r.racers[j].id; id != "" {
				hits[id] = n
			}
		}
		if !x.bot {
			save.Players = append(save.Players, store.Result{PlayerID: x.id, Place: k + 1, FinishMS: ms, Points: l.Got, Hits: hits,
				Stats: map[string]int{"swipes": p.Stats.Swipes, "falls": p.Stats.Falls, "shoves": p.Stats.Shoves, "throws": p.Stats.Throws, "landed": p.Stats.Landed(), "own_goal": p.Stats.OwnGoal}})
		}
	}
	save.Receipts = who
	// The first to 30 wins the evening. If two get there at once, the higher
	// score does, then whoever was ahead in this race.
	best := -1
	for k, l := range out.Lines {
		if l.Points >= winsAt && (best < 0 || l.Points > out.Lines[best].Points) {
			best = k
		}
	}
	if best >= 0 {
		out.Evening = out.Lines[best].Name
		clear(r.score)
	}
	r.results = out
	r.Save(save)
}

// --- what phones are told ---------------------------------------------------------------

func no(c Conn, why string) {
	c.Send(pack(map[string]any{"t": "no", "why": why}))
	c.Close()
}

// No turns a phone away for good, with a reason to show.
func No(c Conn, why string) { no(c, why) }

func pack(v any) []byte {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err) // only our own types get here
	}
	return b
}

func (r *Room) all(v any) { r.broadcast(pack(v)) }

func (r *Room) broadcast(b []byte) {
	for _, m := range r.members {
		if m.conn != nil {
			m.conn.Send(b)
			r.Stats.Sent.Add(1)
		}
	}
}

func (r *Room) tellAll() {
	type who struct {
		Seat   int    `json:"seat"`
		ID     string `json:"id"`
		Name   string `json:"name"`
		Bot    bool   `json:"bot"`
		Here   bool   `json:"here"`
		Points int    `json:"points"`
		Look   Look   `json:"look,omitempty"`
	}
	list := []who{}
	info := Info{People: []string{}}
	for _, m := range r.members {
		list = append(list, who{m.seat, m.id, m.name, m.bot, m.bot || m.conn != nil, r.score[m.key()], m.look})
		if !m.bot {
			info.People = append(info.People, m.id)
		}
	}
	info.Full = len(info.People) >= seats
	host := r.host()
	at := -1
	if host != nil {
		info.Host = host.id
		for i, m := range r.members {
			if m == host {
				at = i
			}
		}
	}
	if r.Info != nil {
		r.Info(info)
	}
	for i, m := range r.members {
		if m.conn != nil {
			m.conn.Send(pack(map[string]any{"t": "room", "code": r.Code, "link": r.Link, "state": r.state, "you": i, "host": at,
				"players": list, "mischief": r.mischief, "races": r.raceNo, "results": r.results}))
		}
	}
}

// show sends everything needed to draw the lobby or the race, now or halfway.
func (r *Room) show(m *member) {
	if m.conn == nil {
		return
	}
	rc := r.world
	rows := make([]string, len(rc.Track.Rows))
	for i, x := range rc.Track.Rows {
		rows[i] = string(x)
	}
	var walls, duds, boxes [][3]int
	for c, until := range rc.Walls {
		walls = append(walls, [3]int{c.X, c.Y, until})
	}
	for c := range rc.Duds {
		duds = append(duds, [3]int{c.X, c.Y, 0})
	}
	for c, at := range rc.Boxes {
		boxes = append(boxes, [3]int{c.X, c.Y, at})
	}
	names, looks := make([]string, seats), make([]Look, seats)
	for i, p := range rc.Players {
		if p.State != race.Absent {
			names[i] = p.Name
		}
		if x := r.at(i); x != nil && r.playing(x) == i {
			looks[i] = x.look
		}
	}
	m.conn.Send(pack(map[string]any{"t": "track", "lobby": rc.Lobby != nil, "rows": rows, "beams": rc.Track.Beams, "lines": rc.Track.Lines,
		"walls": walls, "duds": duds, "boxes": boxes, "gates": rc.Gates, "names": names, "looks": looks, "you": r.playing(m),
		"n": rc.Tick, "s": r.view()}))
}

// view is everyone's state: x, y, state, last swipe dealt with, blinking
// until, effect, effect until, powers held, asleep.
func (r *Room) view() map[string]any {
	ps := make([][]any, len(r.world.Players))
	for i, p := range r.world.Players {
		held := p.Held
		if held == nil {
			held = []string{}
		}
		asleep := 0
		if p.Asleep {
			asleep = 1
		}
		ps[i] = []any{p.Pos.X, p.Pos.Y, p.State, p.Ack, p.BlinkUntil, p.Effect, p.EffectUntil, held, asleep}
	}
	v := map[string]any{"p": ps, "end": r.world.EndAt}
	if r.world.Lobby != nil {
		ready := []int{}
		for i := range r.world.Players {
			if r.world.Ready(i) {
				ready = append(ready, i)
			}
		}
		v["ready"], v["force"] = ready, r.canForce(time.Now())
	}
	return v
}

// snapshot tells everyone what changed: at most 20 times a second, and once a
// second if nothing did.
func (r *Room) snapshot(now bool) {
	r.pending = append(r.pending, r.world.Events...)
	r.world.Events = nil
	since := r.world.Tick - r.lastAt
	if !now && !r.world.Over && (since < sendEvery || (len(r.pending) == 0 && since < 2*sendEvery)) {
		return
	}
	v := pack(r.view())
	if len(r.pending) == 0 && since < race.TicksPerS && bytes.Equal(v, r.last) {
		return
	}
	r.last, r.lastAt = v, r.world.Tick
	out := append([]byte(`{"t":"s","n":`), pack(r.world.Tick)...)
	if len(r.pending) > 0 {
		out = append(append(out, `,"e":`...), pack(r.pending)...)
		r.pending = nil
	}
	out = append(append(out, ','), v[1:]...)
	r.broadcast(out)
}
