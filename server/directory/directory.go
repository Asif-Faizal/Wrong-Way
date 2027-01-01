// Package directory remembers what is happening right now: which server has
// which room, who is online, open invites and rate limits. Nothing in it has to
// survive a restart. With one server it lives in memory, with several in Valkey.
package directory

import (
	"context"
	"time"
)

const (
	Beat       = 5 * time.Second // how often a room server reports in
	serverLife = 15 * time.Second
	roomLife   = time.Minute
	seenLife   = 45 * time.Second // the app asks for news every 15 s
	inviteLife = 10 * time.Minute
)

type Server struct {
	ID       string `json:"id"`
	URL      string `json:"url"` // where phones connect. Empty: wherever they reached the api
	Rooms    int    `json:"rooms"`
	Draining bool   `json:"draining"`
}

type Room struct {
	Code   string   `json:"code"`
	Server string   `json:"server"`
	Host   string   `json:"host"`
	Full   bool     `json:"full"`
	People []string `json:"people"`
}

type Invite struct {
	FromID string    `json:"from_id"`
	From   string    `json:"from"`
	Code   string    `json:"code"`
	At     time.Time `json:"at"`
}

type Presence struct {
	Online bool
	Room   string
}

type Directory interface {
	// Report says that a room server is alive, and what is in its rooms.
	Report(ctx context.Context, s Server, rooms []Room) error
	Leave(ctx context.Context, server string) error
	// Pick is the server with the fewest rooms that still takes new ones.
	Pick(ctx context.Context) (Server, bool, error)
	Server(ctx context.Context, id string) (Server, bool, error)
	// Claim takes a code for a new room. False if it is in use.
	Claim(ctx context.Context, r Room) (bool, error)
	Find(ctx context.Context, code string) (Room, bool, error)
	Drop(ctx context.Context, code string, people []string) error

	Seen(ctx context.Context, player string) error
	Who(ctx context.Context, players []string) (map[string]Presence, error)
	Invite(ctx context.Context, to string, i Invite) error
	Invites(ctx context.Context, to string) ([]Invite, error)
	Forget(ctx context.Context, to, from string) error

	// Allow counts something, and says whether it is still within its limit.
	Allow(ctx context.Context, key string, limit int, per time.Duration) (bool, error)
	Ping(ctx context.Context) error
}
