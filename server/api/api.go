// Package api answers ordinary web requests: players, friends, invites,
// creating and finding rooms, history.
package api

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"log/slog"
	"math/big"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/Asif-Faizal/wrong-way/server/directory"
	"github.com/Asif-Faizal/wrong-way/server/signin"
	"github.com/Asif-Faizal/wrong-way/server/store"
	"github.com/Asif-Faizal/wrong-way/server/ticket"
)

type API struct {
	Store      *store.Store
	Dir        directory.Directory
	Key        []byte
	SignIn     *signin.Check
	MinApp     int    // older apps are asked to update
	Base       string // public address, for invite links. Empty: as asked
	TrustProxy bool   // believe X-Forwarded-For and -Proto
}

// problem is an answer other than yes. Say is shown to the player.
type problem struct {
	status int
	Code   string `json:"error"`
	Say    string `json:"say"`
}

func (p problem) Error() string { return p.Code }

var (
	badInput = problem{400, "bad_input", "that did not make sense."}
	badName  = problem{400, "bad_name", "2 to 12 letters. nothing nasty."}
	signIn   = problem{401, "sign_in", "we do not know you. sign in again."}
	badSign  = problem{400, "bad_sign_in", "that sign-in did not work. try again."}
	noCheck  = problem{503, "no_check", "we could not check that sign-in. try again in a minute."}
	account  = problem{403, "account", "playing with friends needs an account now. sign in, and you keep your friends."}
	noRoom   = problem{404, "no_room", "no such room. check the letters."}
	noPlayer = problem{404, "no_player", "nobody has that code."}
	full     = problem{409, "full", "this room is full."}
	tooMany  = problem{409, "too_many", "that is a lot of friends. too many, in fact."}
	oldApp   = problem{426, "old_app", "your game is too old for this. update it first."}
	slowDown = problem{429, "slow_down", "slow down. try again in a minute."}
	noServer = problem{503, "no_server", "no room for a room. try again in a minute."}
	broken   = problem{500, "broken", "we broke something. try again."}
)

type call struct {
	*http.Request
	me      store.Player
	token   string
	address string
}

type handler func(c *call) (any, error)

func (a *API) Routes(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/guest", a.open(a.guest))
	mux.HandleFunc("POST /v1/sign-in", a.open(a.signIn))
	mux.HandleFunc("DELETE /v1/sign-in", a.anyone(func(c *call) (any, error) { return nil, a.Store.SignOut(c.Context(), c.token) }))
	mux.HandleFunc("GET /v1/me", a.player(func(c *call) (any, error) { return c.me, nil }))
	mux.HandleFunc("PATCH /v1/me", a.player(a.rename))
	mux.HandleFunc("DELETE /v1/me", a.anyone(func(c *call) (any, error) { return nil, a.Store.Delete(c.Context(), c.me.ID) }))
	mux.HandleFunc("POST /v1/rooms", a.player(a.newRoom))
	mux.HandleFunc("GET /v1/rooms/{code}", a.player(a.findRoom))
	mux.HandleFunc("GET /v1/friends", a.player(a.friends))
	mux.HandleFunc("DELETE /v1/friends/{id}", a.player(a.about(a.Store.Unfriend)))
	mux.HandleFunc("POST /v1/friend-requests", a.player(a.ask))
	mux.HandleFunc("POST /v1/friend-requests/{id}/accept", a.player(a.about(a.Store.Accept)))
	mux.HandleFunc("DELETE /v1/friend-requests/{id}", a.player(a.about(a.Store.Ignore)))
	mux.HandleFunc("POST /v1/blocks", a.player(a.block))
	mux.HandleFunc("DELETE /v1/blocks/{id}", a.player(a.about(a.Store.Unblock)))
	mux.HandleFunc("POST /v1/reports", a.player(a.report))
	mux.HandleFunc("POST /v1/invites", a.player(a.invite))
	mux.HandleFunc("DELETE /v1/invites/{id}", a.player(a.about(a.Dir.Forget)))
	mux.HandleFunc("GET /v1/matches", a.player(func(c *call) (any, error) {
		list, err := a.Store.History(c.Context(), c.me.ID)
		return map[string]any{"matches": list}, err
	}))
}

// Address is who is asking, as an address to count requests by.
func Address(r *http.Request, trustProxy bool) string {
	if trustProxy {
		// The last one is what our own proxy saw. The rest is what the phone claims.
		all := strings.Split(r.Header.Get("X-Forwarded-For"), ",")
		if last := strings.TrimSpace(all[len(all)-1]); last != "" {
			return last
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func (a *API) open(do handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		ctx, done := context.WithTimeout(r.Context(), 10*time.Second)
		defer done()
		r = r.WithContext(ctx)
		r.Body = http.MaxBytesReader(w, r.Body, 8<<10)
		c := &call{Request: r, address: Address(r, a.TrustProxy)}
		out, err := func() (any, error) {
			if v, err := strconv.Atoi(r.Header.Get("X-App")); err == nil && v < a.MinApp {
				return nil, oldApp
			}
			if err := a.limit(c, "address:"+c.address, 600, time.Minute); err != nil {
				return nil, err
			}
			return do(c)
		}()
		status := 200
		if err != nil {
			p := broken
			switch {
			case errors.As(err, &p):
			case errors.Is(err, store.ErrNotFound):
				p = noPlayer
			case errors.Is(err, store.ErrFull):
				p = tooMany
			case store.BadInput(err):
				p = badInput
			default:
				slog.Error("request failed", "path", r.Pattern, "err", err)
			}
			status, out = p.status, p
		}
		if out == nil {
			out = struct{}{}
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(status)
		json.NewEncoder(w).Encode(out)
	}
}

// player is for requests that need an account, wherever accounts are needed.
func (a *API) player(do handler) http.HandlerFunc {
	return a.anyone(func(c *call) (any, error) {
		if c.me.Guest && a.SignIn.Needed() {
			return nil, account
		}
		return do(c)
	})
}

func (a *API) anyone(do handler) http.HandlerFunc {
	return a.open(func(c *call) (any, error) {
		token, ok := strings.CutPrefix(c.Header.Get("Authorization"), "Bearer ")
		if !ok {
			return nil, signIn
		}
		me, err := a.Store.Auth(c.Context(), token)
		if errors.Is(err, store.ErrNotFound) {
			return nil, signIn
		} else if err != nil {
			return nil, err
		}
		c.me, c.token = me, token
		if err := a.limit(c, "player:"+me.ID, 120, time.Minute); err != nil {
			return nil, err
		}
		return do(c)
	})
}

// about is for requests that only name another player.
func (a *API) about(do func(ctx context.Context, me, them string) error) handler {
	return func(c *call) (any, error) { return nil, do(c.Context(), c.me.ID, c.PathValue("id")) }
}

func (a *API) limit(c *call, key string, n int, per time.Duration) error {
	ok, err := a.Dir.Allow(c.Context(), key, n, per)
	if err == nil && !ok {
		return slowDown
	}
	return err
}

func body[T any](c *call) (v T, err error) {
	if json.NewDecoder(c.Body).Decode(&v) != nil {
		err = badInput
	}
	return
}

type named struct {
	Name string `json:"name"`
}

// signIn answers with a player, or with new: true if this account has none yet
// and the request had no name for one.
func (a *API) signIn(c *call) (any, error) {
	in, err := body[struct {
		With  string `json:"with"`
		Token string `json:"token"`
		named
	}](c)
	if err != nil {
		return nil, err
	}
	name := ""
	if in.Name != "" {
		if name = CleanName(in.Name); name == "" {
			return nil, badName
		}
	}
	if err := a.limit(c, "sign-in:"+c.address, 120, time.Hour); err != nil {
		return nil, err
	}
	who, err := a.SignIn.Who(c.Context(), in.With, in.Token)
	if errors.Is(err, signin.ErrDown) {
		slog.Error("no keys", "with", in.With, "err", err)
		return nil, noCheck
	} else if err != nil {
		slog.Warn("sign-in refused", "with", in.With, "err", err)
		return nil, badSign
	}
	guest, _ := strings.CutPrefix(c.Header.Get("Authorization"), "Bearer ")
	p, token, err := a.Store.SignIn(c.Context(), in.With, who, guest, name)
	if errors.Is(err, store.ErrNotFound) {
		return map[string]any{"new": true}, nil
	}
	return map[string]any{"player": p, "token": token}, err
}

func (a *API) guest(c *call) (any, error) {
	if a.SignIn.Needed() {
		return nil, account
	}
	in, err := body[named](c)
	if err != nil {
		return nil, err
	}
	name := CleanName(in.Name)
	if name == "" {
		return nil, badName
	}
	// Many phones on mobile data share one address, so this is not strict.
	if err := a.limit(c, "guest:"+c.address, 60, time.Hour); err != nil {
		return nil, err
	}
	p, token, err := a.Store.NewGuest(c.Context(), name)
	return map[string]any{"player": p, "token": token}, err
}

func (a *API) rename(c *call) (any, error) {
	in, err := body[named](c)
	if err != nil {
		return nil, err
	}
	name := CleanName(in.Name)
	if name == "" {
		return nil, badName
	}
	if err := a.limit(c, "rename:"+c.me.ID, 5, time.Hour); err != nil {
		return nil, err
	}
	c.me.Name = name
	return c.me, a.Store.Rename(c.Context(), c.me.ID, name)
}

// --- rooms -----------------------------------------------------------------------

const letters = "BCDFGHJKLMNPQRSTVWXZ" // no vowels, so no words

func roomCode() string {
	b := make([]byte, 5)
	for i := range b {
		k, err := rand.Int(rand.Reader, big.NewInt(int64(len(letters))))
		if err != nil {
			panic(err)
		}
		b[i] = letters[k.Int64()]
	}
	return string(b)
}

// Way is all a phone needs to get into a room.
type Way struct {
	Code   string `json:"code"`
	URL    string `json:"url"`
	Ticket string `json:"ticket"`
	Link   string `json:"link"`
}

func (a *API) base(c *call) string {
	if a.Base != "" {
		return a.Base
	}
	scheme := "http"
	if c.TLS != nil || (a.TrustProxy && c.Header.Get("X-Forwarded-Proto") == "https") {
		scheme = "https"
	}
	return scheme + "://" + c.Host
}

func (a *API) way(c *call, code string, s directory.Server) Way {
	url := s.URL
	if url == "" {
		url = "ws" + strings.TrimPrefix(a.base(c), "http") + "/v1/play"
	}
	return Way{Code: code, URL: url, Link: a.base(c) + "/r/" + code,
		Ticket: ticket.Sign(a.Key, ticket.Ticket{Player: c.me.ID, Name: c.me.Name, Room: code, Server: s.ID})}
}

func (a *API) newRoom(c *call) (any, error) {
	if err := a.limit(c, "room:"+c.me.ID, 10, 10*time.Minute); err != nil {
		return nil, err
	}
	s, ok, err := a.Dir.Pick(c.Context())
	if err != nil {
		return nil, err
	}
	if !ok {
		return nil, noServer
	}
	for range 10 {
		code := roomCode()
		ok, err := a.Dir.Claim(c.Context(), directory.Room{Code: code, Server: s.ID, Host: c.me.ID})
		if err != nil {
			return nil, err
		}
		if ok {
			return a.way(c, code, s), nil
		}
	}
	return nil, noServer
}

func (a *API) findRoom(c *call) (any, error) {
	if err := a.limit(c, "find:"+c.me.ID, 20, time.Minute); err != nil {
		return nil, err
	}
	if err := a.limit(c, "find:"+c.address, 200, time.Minute); err != nil {
		return nil, err
	}
	r, err := a.room(c, strings.ToUpper(c.PathValue("code")))
	if err != nil {
		return nil, err
	}
	s, ok, err := a.Dir.Server(c.Context(), r.Server)
	if err != nil {
		return nil, err
	}
	if !ok {
		return nil, noRoom
	}
	inside := false
	for _, p := range r.People {
		inside = inside || p == c.me.ID
	}
	if r.Full && !inside {
		return nil, full
	}
	return a.way(c, r.Code, s), nil
}

// room finds a room this player may enter. To someone the host has blocked, or
// who has blocked the host, there is no such room.
func (a *API) room(c *call, code string) (directory.Room, error) {
	r, ok, err := a.Dir.Find(c.Context(), code)
	if err != nil {
		return r, err
	}
	if ok && r.Host != "" && r.Host != c.me.ID {
		apart, err := a.Store.Apart(c.Context(), c.me.ID, r.Host)
		if err != nil {
			return r, err
		}
		ok = !apart
	}
	if !ok {
		return r, noRoom
	}
	return r, nil
}

// --- friends ----------------------------------------------------------------------

func (a *API) friends(c *call) (any, error) {
	ctx, id := c.Context(), c.me.ID
	if err := a.Dir.Seen(ctx, id); err != nil {
		return nil, err
	}
	list, err := a.Store.Friends(ctx, id)
	if err != nil {
		return nil, err
	}
	ids := make([]string, len(list))
	for i, f := range list {
		ids[i] = f.ID
	}
	who, err := a.Dir.Who(ctx, ids)
	if err != nil {
		return nil, err
	}
	type friend struct {
		store.Friend
		Online bool   `json:"online"`
		Room   string `json:"room"` // set when you can join
	}
	out := make([]friend, len(list))
	known := map[string]bool{}
	for i, f := range list {
		out[i] = friend{f, who[f.ID].Online, ""}
		known[f.ID] = true
		if code := who[f.ID].Room; code != "" {
			r, err := a.room(c, code)
			if err == nil && !r.Full {
				out[i].Room = code
			} else if err != nil && !errors.Is(err, noRoom) {
				return nil, err
			}
		}
	}
	inbox, err := a.Store.Inbox(ctx, id)
	if err != nil {
		return nil, err
	}
	sent, err := a.Store.Sent(ctx, id)
	if err != nil {
		return nil, err
	}
	blocked, err := a.Store.Blocked(ctx, id)
	if err != nil {
		return nil, err
	}
	all, err := a.Dir.Invites(ctx, id)
	if err != nil {
		return nil, err
	}
	invites := []directory.Invite{}
	for _, i := range all {
		if _, open, err := a.Dir.Find(ctx, i.Code); err != nil {
			return nil, err
		} else if open && known[i.FromID] {
			invites = append(invites, i)
		}
	}
	return map[string]any{"me": c.me, "friends": out, "requests": inbox, "sent": sent, "blocked": blocked, "invites": invites}, nil
}

type target struct {
	PlayerID   string `json:"player_id"`
	FriendCode string `json:"friend_code"`
	Code       string `json:"code"`
	Reason     string `json:"reason"`
}

func (a *API) ask(c *call) (any, error) {
	in, err := body[target](c)
	if err != nil {
		return nil, err
	}
	if err := a.limit(c, "ask:"+c.me.ID, 30, time.Hour); err != nil {
		return nil, err
	}
	if err := a.limit(c, "ask:"+c.address, 300, time.Hour); err != nil {
		return nil, err
	}
	if in.FriendCode != "" {
		code := strings.ToUpper(strings.NewReplacer("-", "", " ", "").Replace(in.FriendCode))
		if in.PlayerID, err = a.Store.ByFriendCode(c.Context(), code); err != nil {
			return nil, err
		}
	}
	if in.PlayerID == c.me.ID {
		return nil, problem{400, "yourself", "that is you."}
	}
	friends, err := a.Store.Ask(c.Context(), c.me.ID, in.PlayerID)
	return map[string]any{"friends": friends}, err
}

func (a *API) block(c *call) (any, error) {
	in, err := body[target](c)
	if err != nil {
		return nil, err
	}
	if err := a.Store.Block(c.Context(), c.me.ID, in.PlayerID); err != nil {
		return nil, err
	}
	return nil, a.Dir.Forget(c.Context(), c.me.ID, in.PlayerID)
}

func (a *API) report(c *call) (any, error) {
	in, err := body[target](c)
	if err != nil {
		return nil, err
	}
	if in.Reason != "name" && in.Reason != "cheating" && in.Reason != "other" {
		return nil, badInput
	}
	if err := a.limit(c, "report:"+c.me.ID, 10, 24*time.Hour); err != nil {
		return nil, err
	}
	return nil, a.Store.Report(c.Context(), c.me.ID, in.PlayerID, in.Reason)
}

func (a *API) invite(c *call) (any, error) {
	in, err := body[target](c)
	if err != nil {
		return nil, err
	}
	yes, err := a.Store.AreFriends(c.Context(), c.me.ID, in.PlayerID)
	if err != nil {
		return nil, err
	}
	if !yes {
		return nil, noPlayer
	}
	r, err := a.room(c, strings.ToUpper(in.Code))
	if err != nil {
		return nil, err
	}
	if err := a.limit(c, "invite:"+c.me.ID+":"+in.PlayerID, 1, time.Minute); err != nil {
		return nil, problem{429, "slow_down", "they heard you. wait a minute."}
	}
	return nil, a.Dir.Invite(c.Context(), in.PlayerID, directory.Invite{FromID: c.me.ID, From: c.me.Name, Code: r.Code, At: time.Now()})
}
