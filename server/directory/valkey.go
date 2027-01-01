package directory

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/redis/go-redis/v9"
)

// Valkey is the directory that several servers share. Every key runs out by
// itself, so a server that dies leaves nothing behind.
type Valkey struct{ c *redis.Client }

func NewValkey(url string) (*Valkey, error) {
	o, err := redis.ParseURL(url)
	if err != nil {
		return nil, err
	}
	return &Valkey{redis.NewClient(o)}, nil
}

func pack(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err) // only our own types get here
	}
	return string(b)
}

func read[T any](ctx context.Context, c *redis.Client, key string) (v T, ok bool, err error) {
	b, err := c.Get(ctx, key).Bytes()
	if errors.Is(err, redis.Nil) {
		return v, false, nil
	}
	if err == nil {
		err = json.Unmarshal(b, &v)
	}
	return v, err == nil, err
}

func (d *Valkey) Report(ctx context.Context, s Server, rooms []Room) error {
	// In parts, so that thousands of rooms are not one huge message.
	for {
		n := min(200, len(rooms))
		_, err := d.c.Pipelined(ctx, func(p redis.Pipeliner) error {
			p.Set(ctx, "server:"+s.ID, pack(s), serverLife)
			p.ZAdd(ctx, "servers", redis.Z{Score: float64(time.Now().Unix()), Member: s.ID})
			for _, r := range rooms[:n] {
				p.Set(ctx, "room:"+r.Code, pack(r), roomLife)
				for _, who := range r.People {
					p.Set(ctx, "in:"+who, r.Code, serverLife)
					p.Set(ctx, "seen:"+who, 1, seenLife)
				}
			}
			return nil
		})
		if rooms = rooms[n:]; err != nil || len(rooms) == 0 {
			return err
		}
	}
}

func (d *Valkey) Leave(ctx context.Context, server string) error {
	return d.c.Del(ctx, "server:"+server).Err()
}

func (d *Valkey) Pick(ctx context.Context) (best Server, ok bool, err error) {
	d.c.ZRemRangeByScore(ctx, "servers", "-inf", itoa(time.Now().Add(-time.Hour).Unix()))
	ids, err := d.c.ZRange(ctx, "servers", 0, -1).Result()
	if err != nil {
		return
	}
	for _, id := range ids {
		s, live, err := d.Server(ctx, id)
		if err != nil {
			return best, false, err
		}
		if live && !s.Draining && (!ok || s.Rooms < best.Rooms) {
			best, ok = s, true
		}
	}
	return
}

func itoa(n int64) string { return pack(n) }

func (d *Valkey) Server(ctx context.Context, id string) (Server, bool, error) {
	return read[Server](ctx, d.c, "server:"+id)
}

func (d *Valkey) Claim(ctx context.Context, r Room) (bool, error) {
	err := d.c.SetArgs(ctx, "room:"+r.Code, pack(r), redis.SetArgs{Mode: "NX", TTL: roomLife}).Err()
	if errors.Is(err, redis.Nil) {
		return false, nil
	}
	return err == nil, err
}

func (d *Valkey) Find(ctx context.Context, code string) (Room, bool, error) {
	return read[Room](ctx, d.c, "room:"+code)
}

func (d *Valkey) Drop(ctx context.Context, code string, people []string) error {
	keys := []string{"room:" + code}
	for _, p := range people {
		if in, _ := d.c.Get(ctx, "in:"+p).Result(); in == code {
			keys = append(keys, "in:"+p)
		}
	}
	return d.c.Del(ctx, keys...).Err()
}

func (d *Valkey) Seen(ctx context.Context, player string) error {
	return d.c.Set(ctx, "seen:"+player, 1, seenLife).Err()
}

func (d *Valkey) Who(ctx context.Context, players []string) (map[string]Presence, error) {
	out := map[string]Presence{}
	if len(players) == 0 {
		return out, nil
	}
	var keys []string
	for _, p := range players {
		keys = append(keys, "seen:"+p, "in:"+p)
	}
	got, err := d.c.MGet(ctx, keys...).Result()
	if err != nil {
		return nil, err
	}
	for i, p := range players {
		code, _ := got[2*i+1].(string)
		out[p] = Presence{Online: got[2*i] != nil, Room: code}
	}
	return out, nil
}

func (d *Valkey) Invite(ctx context.Context, to string, i Invite) error {
	_, err := d.c.Pipelined(ctx, func(p redis.Pipeliner) error {
		p.HSet(ctx, "invites:"+to, i.FromID, pack(i))
		p.Expire(ctx, "invites:"+to, inviteLife)
		return nil
	})
	return err
}

func (d *Valkey) Invites(ctx context.Context, to string) ([]Invite, error) {
	all, err := d.c.HGetAll(ctx, "invites:"+to).Result()
	out := []Invite{}
	for _, text := range all {
		var i Invite
		// The key lives as long as its newest invite, so older ones are checked here.
		if json.Unmarshal([]byte(text), &i) == nil && time.Since(i.At) < inviteLife {
			out = append(out, i)
		}
	}
	newest(out)
	return out, err
}

func (d *Valkey) Forget(ctx context.Context, to, from string) error {
	return d.c.HDel(ctx, "invites:"+to, from).Err()
}

var count = redis.NewScript(`
local n = redis.call('incr', KEYS[1])
if n == 1 then redis.call('pexpire', KEYS[1], ARGV[1]) end
return n`)

func (d *Valkey) Allow(ctx context.Context, key string, limit int, per time.Duration) (bool, error) {
	n, err := count.Run(ctx, d.c, []string{"limit:" + key}, per.Milliseconds()).Int()
	return n <= limit, err
}

func (d *Valkey) Ping(ctx context.Context) error { return d.c.Ping(ctx).Err() }
