package directory

import (
	"context"
	"sort"
	"sync"
	"time"
)

type timed[T any] struct {
	v     T
	until time.Time
}

type counter struct {
	n     int
	until time.Time
}

// Memory is the directory for one server.
type Memory struct {
	mu      sync.Mutex
	now     func() time.Time
	servers map[string]timed[Server]
	rooms   map[string]timed[Room]
	in      map[string]timed[string]
	seen    map[string]time.Time
	invites map[string]map[string]timed[Invite]
	counts  map[string]counter
	swept   time.Time
}

func NewMemory() *Memory {
	return &Memory{now: time.Now, servers: map[string]timed[Server]{}, rooms: map[string]timed[Room]{}, in: map[string]timed[string]{},
		seen: map[string]time.Time{}, invites: map[string]map[string]timed[Invite]{}, counts: map[string]counter{}}
}

func get[T any](m map[string]timed[T], key string, now time.Time) (v T, ok bool) {
	t, ok := m[key]
	if !ok || now.After(t.until) {
		return v, false
	}
	return t.v, true
}

func sweep[T any](m map[string]timed[T], now time.Time) {
	for k, t := range m {
		if now.After(t.until) {
			delete(m, k)
		}
	}
}

// lock also clears out what has run out, once a minute.
func (d *Memory) lock() time.Time {
	d.mu.Lock()
	now := d.now()
	if now.Sub(d.swept) > time.Minute {
		d.swept = now
		sweep(d.servers, now)
		sweep(d.rooms, now)
		sweep(d.in, now)
		for k, t := range d.seen {
			if now.After(t) {
				delete(d.seen, k)
			}
		}
		for k, m := range d.invites {
			if sweep(m, now); len(m) == 0 {
				delete(d.invites, k)
			}
		}
		for k, c := range d.counts {
			if now.After(c.until) {
				delete(d.counts, k)
			}
		}
	}
	return now
}

func (d *Memory) Report(_ context.Context, s Server, rooms []Room) error {
	now := d.lock()
	defer d.mu.Unlock()
	d.servers[s.ID] = timed[Server]{s, now.Add(serverLife)}
	for _, r := range rooms {
		d.rooms[r.Code] = timed[Room]{r, now.Add(roomLife)}
		for _, p := range r.People {
			d.in[p] = timed[string]{r.Code, now.Add(serverLife)}
			d.seen[p] = now.Add(seenLife)
		}
	}
	return nil
}

func (d *Memory) Leave(_ context.Context, server string) error {
	d.lock()
	defer d.mu.Unlock()
	delete(d.servers, server)
	return nil
}

func (d *Memory) Pick(context.Context) (best Server, ok bool, err error) {
	now := d.lock()
	defer d.mu.Unlock()
	for id := range d.servers {
		if s, live := get(d.servers, id, now); live && !s.Draining && (!ok || s.Rooms < best.Rooms) {
			best, ok = s, true
		}
	}
	return best, ok, nil
}

func (d *Memory) Server(_ context.Context, id string) (Server, bool, error) {
	now := d.lock()
	defer d.mu.Unlock()
	s, ok := get(d.servers, id, now)
	return s, ok, nil
}

func (d *Memory) Claim(_ context.Context, r Room) (bool, error) {
	now := d.lock()
	defer d.mu.Unlock()
	if _, taken := get(d.rooms, r.Code, now); taken {
		return false, nil
	}
	d.rooms[r.Code] = timed[Room]{r, now.Add(roomLife)}
	return true, nil
}

func (d *Memory) Find(_ context.Context, code string) (Room, bool, error) {
	now := d.lock()
	defer d.mu.Unlock()
	r, ok := get(d.rooms, code, now)
	return r, ok, nil
}

func (d *Memory) Drop(_ context.Context, code string, people []string) error {
	d.lock()
	defer d.mu.Unlock()
	delete(d.rooms, code)
	for _, p := range people {
		if d.in[p].v == code {
			delete(d.in, p)
		}
	}
	return nil
}

func (d *Memory) Seen(_ context.Context, player string) error {
	now := d.lock()
	defer d.mu.Unlock()
	d.seen[player] = now.Add(seenLife)
	return nil
}

func (d *Memory) Who(_ context.Context, players []string) (map[string]Presence, error) {
	now := d.lock()
	defer d.mu.Unlock()
	out := map[string]Presence{}
	for _, p := range players {
		code, _ := get(d.in, p, now)
		out[p] = Presence{Online: now.Before(d.seen[p]), Room: code}
	}
	return out, nil
}

func (d *Memory) Invite(_ context.Context, to string, i Invite) error {
	now := d.lock()
	defer d.mu.Unlock()
	if d.invites[to] == nil {
		d.invites[to] = map[string]timed[Invite]{}
	}
	d.invites[to][i.FromID] = timed[Invite]{i, now.Add(inviteLife)}
	return nil
}

func (d *Memory) Invites(_ context.Context, to string) ([]Invite, error) {
	now := d.lock()
	defer d.mu.Unlock()
	out := []Invite{}
	for from := range d.invites[to] {
		if i, ok := get(d.invites[to], from, now); ok {
			out = append(out, i)
		}
	}
	newest(out)
	return out, nil
}

func newest(list []Invite) {
	sort.Slice(list, func(a, b int) bool { return list[a].At.After(list[b].At) })
}

func (d *Memory) Forget(_ context.Context, to, from string) error {
	d.lock()
	defer d.mu.Unlock()
	delete(d.invites[to], from)
	return nil
}

func (d *Memory) Allow(_ context.Context, key string, limit int, per time.Duration) (bool, error) {
	now := d.lock()
	defer d.mu.Unlock()
	c := d.counts[key]
	if now.After(c.until) {
		c = counter{until: now.Add(per)}
	}
	c.n++
	d.counts[key] = c
	return c.n <= limit, nil
}

func (d *Memory) Ping(context.Context) error { return nil }
