package api

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/Asif-Faizal/wrong-way/server/directory"
	"github.com/Asif-Faizal/wrong-way/server/store"
	"github.com/Asif-Faizal/wrong-way/server/ticket"
)

type world struct {
	t   *testing.T
	api *API
	mux *http.ServeMux
	db  *pgx.Conn
}

type phone struct {
	*world
	token string
	store.Player
}

// setup needs a PostgreSQL that may be wiped: TEST_DATABASE_URL.
func setup(t *testing.T) *world {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("set TEST_DATABASE_URL to an empty PostgreSQL 18 to run this")
	}
	ctx := context.Background()
	db, err := pgx.Connect(ctx, url)
	must(t, err)
	t.Cleanup(func() { db.Close(ctx) })
	_, err = db.Exec(ctx, `drop schema public cascade; create schema public`)
	must(t, err)
	s, err := store.Open(ctx, url)
	must(t, err)
	t.Cleanup(s.Close)
	var wg sync.WaitGroup // two servers starting at once
	for range 2 {
		wg.Go(func() {
			if err := s.Migrate(ctx); err != nil {
				t.Error(err)
			}
			if err := s.Tidy(ctx, time.Now()); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	w := &world{t: t, db: db, mux: http.NewServeMux(), api: &API{Store: s, Dir: directory.NewMemory(), Key: []byte("k"), MinApp: 13}}
	w.api.Routes(w.mux)
	must(t, w.api.Dir.Report(ctx, directory.Server{ID: "s"}, nil))
	return w
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func (w *world) do(token, method, path string, in any, want int) map[string]any {
	w.t.Helper()
	b, _ := json.Marshal(in)
	r := httptest.NewRequest(method, path, bytes.NewReader(b))
	r.Header.Set("X-App", "13")
	if token != "" {
		r.Header.Set("Authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	w.mux.ServeHTTP(rec, r)
	out := map[string]any{}
	must(w.t, json.Unmarshal(rec.Body.Bytes(), &out))
	if rec.Code != want {
		w.t.Fatalf("%s %s: %d %v, want %d", method, path, rec.Code, out, want)
	}
	return out
}

func (w *world) guest(name string) *phone {
	w.t.Helper()
	out := w.do("", "POST", "/v1/guest", map[string]any{"name": name}, 200)
	p := &phone{world: w, token: out["token"].(string)}
	b, _ := json.Marshal(out["player"])
	json.Unmarshal(b, &p.Player)
	return p
}

type m = map[string]any

func (p *phone) ask(method, path string, in any, want int) map[string]any {
	p.t.Helper()
	return p.do(p.token, method, path, in, want)
}

func (p *phone) list(key string) []any {
	p.t.Helper()
	return p.ask("GET", "/v1/friends", nil, 200)[key].([]any)
}

func (p *phone) sees(key string, n int) {
	p.t.Helper()
	if got := p.list(key); len(got) != n {
		p.t.Fatalf("%s sees %d %s, want %d: %v", p.Name, len(got), key, n, got)
	}
}

func TestService(t *testing.T) {
	w := setup(t)
	ctx := context.Background()

	for _, bad := range []string{"", "a", "far too long a name", "f.u.c.k", "h1tler", "a\nb\u200b", "..."} {
		w.do("", "POST", "/v1/guest", m{"name": bad}, 400)
	}
	asif, sam, raj := w.guest("  Asif "), w.guest("sam"), w.guest("राज")
	if asif.Name != "asif" || len(asif.FriendCode) != 8 {
		t.Fatal(asif.Player)
	}
	w.do("nope", "GET", "/v1/me", nil, 401)
	asif.ask("PATCH", "/v1/me", m{"name": "asif f"}, 200)
	if asif.ask("GET", "/v1/me", nil, 200)["name"] != "asif f" {
		t.Fatal("not renamed")
	}
	old := httptest.NewRequest("GET", "/v1/me", nil)
	old.Header.Set("X-App", "12")
	rec := httptest.NewRecorder()
	w.mux.ServeHTTP(rec, old)
	if rec.Code != 426 {
		t.Fatal("an old app got in", rec.Code)
	}

	// Asking, ignoring, crossed requests.
	asif.ask("POST", "/v1/friend-requests", m{"friend_code": "BBBBBBBB"}, 404)
	asif.ask("POST", "/v1/friend-requests", m{"friend_code": asif.FriendCode}, 400)
	asif.ask("POST", "/v1/friend-requests", m{"player_id": "not an id"}, 400)
	code := sam.FriendCode[:4] + "-" + sam.FriendCode[4:]
	asif.ask("POST", "/v1/friend-requests", m{"friend_code": code}, 200)
	asif.ask("POST", "/v1/friend-requests", m{"friend_code": code}, 200)
	sam.sees("requests", 1)
	asif.sees("sent", 1)
	sam.ask("DELETE", "/v1/friend-requests/"+asif.ID, nil, 200)
	sam.sees("requests", 0)
	asif.sees("sent", 1) // cannot tell
	if sam.ask("POST", "/v1/friend-requests", m{"player_id": asif.ID}, 200)["friends"] != true {
		t.Fatal("they asked each other and are not friends")
	}
	asif.sees("friends", 1)
	asif.sees("sent", 0)
	raj.ask("POST", "/v1/friend-requests/"+sam.ID+"/accept", nil, 404)
	raj.ask("POST", "/v1/friend-requests", m{"player_id": asif.ID}, 200)
	asif.ask("POST", "/v1/friend-requests/"+raj.ID+"/accept", nil, 200)
	asif.ask("POST", "/v1/friend-requests/"+raj.ID+"/accept", nil, 200)
	asif.sees("friends", 2)

	// Two people asking each other in the same moment, many times over.
	for range 20 {
		a, b := w.guest("aa"), w.guest("bb")
		var wg sync.WaitGroup
		wg.Go(func() { a.ask("POST", "/v1/friend-requests", m{"player_id": b.ID}, 200) })
		wg.Go(func() { b.ask("POST", "/v1/friend-requests", m{"player_id": a.ID}, 200) })
		wg.Wait()
		a.sees("friends", 1)
		b.sees("friends", 1)
	}

	// Rooms and invites.
	way := asif.ask("POST", "/v1/rooms", nil, 200)
	room := way["code"].(string)
	tk, err := ticket.Read([]byte("k"), way["ticket"].(string))
	if err != nil || tk.Player != asif.ID || tk.Room != room || tk.Name != "asif f" || !tk.Fresh(time.Now()) {
		t.Fatal(tk, err)
	}
	if way["url"] != "ws://example.com/v1/play" || way["link"] != "http://example.com/r/"+room {
		t.Fatal(way)
	}
	sam.ask("GET", "/v1/rooms/"+room, nil, 200)
	sam.ask("GET", "/v1/rooms/BBBBB", nil, 404)
	asif.ask("POST", "/v1/invites", m{"player_id": sam.ID, "code": room}, 200)
	asif.ask("POST", "/v1/invites", m{"player_id": sam.ID, "code": room}, 429)
	sam.ask("POST", "/v1/invites", m{"player_id": raj.ID, "code": room}, 404) // not friends
	sam.sees("invites", 1)
	must(t, w.api.Dir.Report(ctx, directory.Server{ID: "s", Rooms: 1}, []directory.Room{{Code: room, Server: "s", Host: asif.ID, Full: true, People: []string{asif.ID, raj.ID}}}))
	sam.ask("GET", "/v1/rooms/"+room, nil, 409)
	raj.ask("GET", "/v1/rooms/"+room, nil, 200) // was in it, so may come back
	must(t, w.api.Dir.Report(ctx, directory.Server{ID: "s", Rooms: 1}, []directory.Room{{Code: room, Server: "s", Host: asif.ID, People: []string{asif.ID}}}))
	if f := sam.list("friends")[0].(m); f["online"] != true || f["room"] != room {
		t.Fatal(f)
	}

	// A result, sent twice, counts once.
	ms := 251000
	match := store.Match{ID: store.NewMatchID(), Started: time.Now().Add(-5 * time.Minute), Ended: time.Now(), Seed: 1<<63 + 5, Version: 1, Mischief: "normal", Racers: 3,
		Receipts: []any{}, Players: []store.Result{
			{PlayerID: asif.ID, Place: 1, FinishMS: &ms, Points: 10, Stats: m{"falls": 2}, Hits: map[string]int{sam.ID: 4}},
			{PlayerID: sam.ID, Place: 2, Points: 7, Stats: m{}, Hits: map[string]int{asif.ID: 1}},
			{PlayerID: raj.ID, Place: 3, Points: 5, Stats: m{}}}}
	for range 2 {
		must(t, w.api.Store.SaveMatch(ctx, match))
	}
	f := sam.list("friends")[0].(m)
	if f["played"] != 1.0 || f["beat_them"] != 0.0 || f["beat_you"] != 1.0 || f["hit_you"] != 4.0 || f["hit_them"] != 1.0 {
		t.Fatal(f)
	}
	past := asif.ask("GET", "/v1/matches", nil, 200)["matches"].([]any)
	if len(past) != 1 || past[0].(m)["finish_ms"] != 251000.0 || len(past[0].(m)["with"].([]any)) != 2 {
		t.Fatal(past)
	}

	// Blocking: gone from the list, no way in, and the other one is not told.
	asif.ask("POST", "/v1/blocks", m{"player_id": sam.ID}, 200)
	sam.sees("friends", 0)
	sam.sees("invites", 0)
	sam.ask("GET", "/v1/rooms/"+room, nil, 404)
	sam.ask("POST", "/v1/friend-requests", m{"player_id": asif.ID}, 200)
	asif.sees("requests", 0)
	asif.sees("blocked", 1)
	asif.ask("DELETE", "/v1/blocks/"+sam.ID, nil, 200)
	asif.sees("blocked", 0)
	sam.ask("GET", "/v1/rooms/"+room, nil, 200)

	raj.ask("POST", "/v1/reports", m{"player_id": sam.ID, "reason": "being sam"}, 400)
	raj.ask("POST", "/v1/reports", m{"player_id": sam.ID, "reason": "name"}, 200)
	open, err := w.api.Store.Reports(ctx)
	if err != nil || len(open) != 1 || open[0].NameThen != "sam" {
		t.Fatal(open, err)
	}

	// Deleting an account takes everything that names it.
	raj.ask("DELETE", "/v1/me", nil, 200)
	raj.ask("GET", "/v1/me", nil, 401)
	asif.sees("friends", 0)
	var left int
	must(t, w.db.QueryRow(ctx, `select (select count(*) from match_players where player_id = $1) + (select count(*) from friendships where friend_id = $1) + (select count(*) from sessions where player_id = $1)`, raj.ID).Scan(&left))
	if left != 0 {
		t.Fatal(left, "rows still name a deleted player")
	}
	must(t, w.api.Store.SaveMatch(ctx, store.Match{ID: store.NewMatchID(), Started: time.Now(), Ended: time.Now(), Receipts: []any{}, Players: []store.Result{{PlayerID: raj.ID, Place: 1, Stats: m{}}}}))
	must(t, w.db.QueryRow(ctx, `select count(*) from match_players where player_id = $1`, raj.ID).Scan(&left))
	if left != 0 {
		t.Fatal("a late result brought a deleted player back")
	}

	// Old months go, new ones are there in time.
	parts := func() (n int) {
		must(t, w.db.QueryRow(ctx, `select count(*) from pg_inherits where inhparent = 'matches'::regclass`).Scan(&n))
		return
	}
	before := parts()
	must(t, w.api.Store.Tidy(ctx, time.Now().AddDate(0, 5, 0)))
	if before != 4 || parts() < 4 || parts() > 7 {
		t.Fatal(before, parts())
	}
	var kept int
	must(t, w.db.QueryRow(ctx, `select count(*) from matches`).Scan(&kept))
	if kept != 0 {
		t.Fatal("races from five months ago are still there")
	}
}
