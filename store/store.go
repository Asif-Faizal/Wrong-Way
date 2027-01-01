// Package store is everything that must last: players, sign-ins, friends and
// results, in PostgreSQL. A race never waits for it.
package store

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"embed"
	"encoding/base64"
	"errors"
	"fmt"
	"math/big"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	sessionLife = 365 * 24 * time.Hour
	KeepDays    = 90
	FriendLimit = 200
	letters     = "BCDFGHJKLMNPQRSTVWXZ" // no vowels, so no words
)

var (
	ErrNotFound = errors.New("not found")
	ErrFull     = errors.New("too many")
)

//go:embed migrations/*.sql
var migrations embed.FS

type Store struct{ db *pgxpool.Pool }

type Player struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	FriendCode string `json:"friend_code"`
	Look       int    `json:"look"`
	Guest      bool   `json:"guest"` // never signed in with Google or Apple
}

func Open(ctx context.Context, url string) (*Store, error) {
	db, err := pgxpool.New(ctx, url)
	if err != nil {
		return nil, err
	}
	// The database may still be starting.
	for try := 0; ; try++ {
		if err = db.Ping(ctx); err == nil {
			return &Store{db}, nil
		}
		if try == 30 || ctx.Err() != nil {
			db.Close()
			return nil, fmt.Errorf("no database: %w", err)
		}
		time.Sleep(time.Second)
	}
}

func (s *Store) Close()                         { s.db.Close() }
func (s *Store) Ping(ctx context.Context) error { return s.db.Ping(ctx) }

func (s *Store) tx(ctx context.Context, do func(pgx.Tx) error) error {
	return pgx.BeginFunc(ctx, s.db, do)
}

// Migrate brings the database up to date. Several servers may start at once.
func (s *Store) Migrate(ctx context.Context) error {
	return s.tx(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `select pg_advisory_xact_lock(7201)`); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `create table if not exists migrations (name text primary key, at timestamptz not null default now())`); err != nil {
			return err
		}
		files, err := migrations.ReadDir("migrations")
		if err != nil {
			return err
		}
		for _, f := range files {
			var done bool
			if err := tx.QueryRow(ctx, `select exists (select from migrations where name = $1)`, f.Name()).Scan(&done); err != nil {
				return err
			}
			if done {
				continue
			}
			sql, err := migrations.ReadFile("migrations/" + f.Name())
			if err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, string(sql)); err != nil {
				return fmt.Errorf("%s: %w", f.Name(), err)
			}
			if _, err := tx.Exec(ctx, `insert into migrations (name) values ($1)`, f.Name()); err != nil {
				return err
			}
		}
		return nil
	})
}

// Tidy adds the months ahead, and drops months that are over 90 days old and
// sign-ins that have run out. Run it at the start and once a day.
func (s *Store) Tidy(ctx context.Context, now time.Time) error {
	return s.tx(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `select pg_advisory_xact_lock(7202)`); err != nil {
			return err
		}
		now = now.UTC()
		first := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC)
		for _, table := range []string{"matches", "match_players"} {
			for i := -1; i <= 2; i++ {
				from := first.AddDate(0, i, 0)
				if _, err := tx.Exec(ctx, fmt.Sprintf(`create table if not exists %s_%s partition of %s for values from ('%s') to ('%s')`,
					table, from.Format("2006_01"), table, from.Format(time.DateOnly), from.AddDate(0, 1, 0).Format(time.DateOnly))); err != nil {
					return err
				}
			}
			rows, _ := tx.Query(ctx, `select c.relname from pg_inherits i join pg_class c on c.oid = i.inhrelid where i.inhparent = $1::text::regclass`, table)
			parts, err := pgx.CollectRows(rows, pgx.RowTo[string])
			if err != nil {
				return err
			}
			for _, p := range parts {
				month, err := time.Parse("2006_01", p[len(table)+1:])
				if err != nil || month.AddDate(0, 1, KeepDays).After(now) {
					continue
				}
				if _, err := tx.Exec(ctx, "drop table "+pgx.Identifier{p}.Sanitize()); err != nil {
					return err
				}
			}
		}
		_, err := tx.Exec(ctx, `delete from sessions where expires_at < now()`)
		return err
	})
}

// --- players and sign-ins ------------------------------------------------------

func newCode(n int) string {
	b := make([]byte, n)
	for i := range b {
		k, err := rand.Int(rand.Reader, big.NewInt(int64(len(letters))))
		if err != nil {
			panic(err)
		}
		b[i] = letters[k.Int64()]
	}
	return string(b)
}

func hash(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

func newToken() string {
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		panic(err)
	}
	return base64.RawURLEncoding.EncodeToString(raw)
}

func addSession(ctx context.Context, tx pgx.Tx, id string) (token string, err error) {
	token = newToken()
	_, err = tx.Exec(ctx, `insert into sessions (token_hash, player_id, expires_at) values ($1, $2, $3)`, hash(token), id, time.Now().Add(sessionLife))
	return
}

func addPlayer(ctx context.Context, tx pgx.Tx, name string) (p Player, err error) {
	for range 5 {
		p = Player{Name: name, FriendCode: newCode(8), Guest: true}
		err = tx.QueryRow(ctx, `insert into players (name, friend_code) values ($1, $2) on conflict (friend_code) do nothing returning id`, p.Name, p.FriendCode).Scan(&p.ID)
		if !errors.Is(err, pgx.ErrNoRows) { // no row: someone has that friend code
			break
		}
	}
	return
}

// NewGuest makes a player who is known only by this phone's token.
func (s *Store) NewGuest(ctx context.Context, name string) (p Player, token string, err error) {
	err = s.tx(ctx, func(tx pgx.Tx) (err error) {
		if p, err = addPlayer(ctx, tx, name); err == nil {
			token, err = addSession(ctx, tx, p.ID)
		}
		return
	})
	return
}

// SignIn finds the player behind a Google or Apple account. For a new one it
// takes over the guest this phone was, if any, or else makes a player. Without
// a name for that one it answers ErrNotFound.
func (s *Store) SignIn(ctx context.Context, provider, subject, guest, name string) (p Player, token string, err error) {
	err = s.tx(ctx, func(tx pgx.Tx) error {
		// Two phones may be first at the same moment.
		if _, err := tx.Exec(ctx, `select pg_advisory_xact_lock(hashtextextended($1 || ' ' || $2, 2))`, provider, subject); err != nil {
			return err
		}
		const fields = `select p.id, p.name, p.friend_code, p.look from players p `
		find := func(sql string, args ...any) error {
			return tx.QueryRow(ctx, fields+sql, args...).Scan(&p.ID, &p.Name, &p.FriendCode, &p.Look)
		}
		err := find(`join identities i on i.player_id = p.id where i.provider = $1 and i.subject = $2`, provider, subject)
		if errors.Is(err, pgx.ErrNoRows) {
			if guest != "" {
				// The lock keeps two accounts from taking over the same guest.
				err = find(`join sessions s on s.player_id = p.id where s.token_hash = $1 and s.expires_at > now()
					and not exists (select from identities where player_id = p.id) for update of p`, hash(guest))
			}
			if errors.Is(err, pgx.ErrNoRows) {
				if name == "" {
					return ErrNotFound
				}
				p, err = addPlayer(ctx, tx, name)
			}
			if err == nil {
				_, err = tx.Exec(ctx, `insert into identities (provider, subject, player_id) values ($1, $2, $3)`, provider, subject, p.ID)
			}
		}
		if err != nil {
			return err
		}
		p.Guest = false
		token, err = addSession(ctx, tx, p.ID)
		return err
	})
	return
}

// SignOut forgets one phone.
func (s *Store) SignOut(ctx context.Context, token string) error {
	_, err := s.db.Exec(ctx, `delete from sessions where token_hash = $1`, hash(token))
	return err
}

func isCode(err error, code string) bool {
	var pg *pgconn.PgError
	return errors.As(err, &pg) && pg.Code == code
}

// BadInput is whether an error came from something the phone sent, such as an
// id that is not one or a player who is gone.
func BadInput(err error) bool {
	return isCode(err, "22P02") || isCode(err, "23503") || isCode(err, "23514") || isCode(err, "22021")
}

// Auth finds whose token this is. A sign-in in use never runs out.
func (s *Store) Auth(ctx context.Context, token string) (p Player, err error) {
	var expires, seen time.Time
	err = s.db.QueryRow(ctx, `
		select p.id, p.name, p.friend_code, p.look, not exists (select from identities where player_id = p.id), s.expires_at, p.last_seen_at
		from sessions s join players p on p.id = s.player_id
		where s.token_hash = $1 and s.expires_at > now()`, hash(token)).
		Scan(&p.ID, &p.Name, &p.FriendCode, &p.Look, &p.Guest, &expires, &seen)
	if errors.Is(err, pgx.ErrNoRows) {
		return p, ErrNotFound
	}
	if err != nil {
		return p, err
	}
	// Written at most once an hour and once a month, not with every request.
	if time.Since(seen) > time.Hour {
		_, err = s.db.Exec(ctx, `update players set last_seen_at = now() where id = $1`, p.ID)
	}
	if err == nil && time.Until(expires) < sessionLife-30*24*time.Hour {
		_, err = s.db.Exec(ctx, `update sessions set expires_at = $2 where token_hash = $1`, hash(token), time.Now().Add(sessionLife))
	}
	return p, err
}

func (s *Store) Rename(ctx context.Context, id, name string) error {
	_, err := s.db.Exec(ctx, `update players set name = $2 where id = $1`, id, name)
	return err
}

// Delete removes a player and everything that names them.
func (s *Store) Delete(ctx context.Context, id string) error {
	return s.tx(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `delete from match_players where player_id = $1`, id); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `delete from players where id = $1`, id)
		return err
	})
}

func (s *Store) ByFriendCode(ctx context.Context, code string) (id string, err error) {
	err = s.db.QueryRow(ctx, `select id from players where friend_code = $1`, code).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		err = ErrNotFound
	}
	return
}

// --- friends ---------------------------------------------------------------------

type Friend struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Played int    `json:"played"`
	Beat   int    `json:"beat_them"`
	Lost   int    `json:"beat_you"`
	Hit    int    `json:"hit_them"`
	WasHit int    `json:"hit_you"`
}

type Person struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

func (s *Store) Friends(ctx context.Context, id string) ([]Friend, error) {
	rows, _ := s.db.Query(ctx, `
		select p.id, p.name, mine.played, mine.beat_them, theirs.beat_them, mine.hit_them, theirs.hit_them
		from friendships mine
		join friendships theirs on theirs.player_id = mine.friend_id and theirs.friend_id = mine.player_id
		join players p on p.id = mine.friend_id
		where mine.player_id = $1 order by lower(p.name), p.id`, id)
	return pgx.CollectRows(rows, pgx.RowToStructByPos[Friend])
}

func (s *Store) people(ctx context.Context, sql, id string) ([]Person, error) {
	rows, _ := s.db.Query(ctx, sql, id)
	return pgx.CollectRows(rows, pgx.RowToStructByPos[Person])
}

// Inbox is who is waiting for an answer from this player.
func (s *Store) Inbox(ctx context.Context, id string) ([]Person, error) {
	return s.people(ctx, `select p.id, p.name from friend_requests r join players p on p.id = r.from_id
		where r.to_id = $1 and not r.ignored order by r.created_at desc limit 50`, id)
}

func (s *Store) Sent(ctx context.Context, id string) ([]Person, error) {
	return s.people(ctx, `select p.id, p.name from friend_requests r join players p on p.id = r.to_id
		where r.from_id = $1 order by r.created_at desc limit 50`, id)
}

func (s *Store) Blocked(ctx context.Context, id string) ([]Person, error) {
	return s.people(ctx, `select p.id, p.name from blocks b join players p on p.id = b.blocked_id
		where b.player_id = $1 order by b.created_at desc`, id)
}

func (s *Store) AreFriends(ctx context.Context, a, b string) (yes bool, err error) {
	err = s.db.QueryRow(ctx, `select exists (select from friendships where player_id = $1 and friend_id = $2)`, a, b).Scan(&yes)
	return
}

// Apart is whether either of two players has blocked the other.
func (s *Store) Apart(ctx context.Context, a, b string) (yes bool, err error) {
	err = s.db.QueryRow(ctx, `select exists (select from blocks where (player_id = $1 and blocked_id = $2) or (player_id = $2 and blocked_id = $1))`, a, b).Scan(&yes)
	return
}

// one at a time for a pair of players, whichever of them asks
func lockPair(ctx context.Context, tx pgx.Tx, a, b string) error {
	_, err := tx.Exec(ctx, `select pg_advisory_xact_lock(hashtextextended(least($1::uuid, $2::uuid)::text || greatest($1::uuid, $2::uuid)::text, 1))`, a, b)
	return err
}

// Ask sends a friend request. If the other one had already asked, even if that
// was ignored, they are friends at once. To someone who has blocked you it
// looks as if it was sent.
func (s *Store) Ask(ctx context.Context, from, to string) (friends bool, err error) {
	if from == to {
		return false, ErrNotFound
	}
	err = s.tx(ctx, func(tx pgx.Tx) error {
		if err := lockPair(ctx, tx, from, to); err != nil {
			return err
		}
		var already, apart, mine bool
		var count, open int
		if err := tx.QueryRow(ctx, `select
			exists (select from friendships where player_id = $1 and friend_id = $2),
			exists (select from blocks where player_id = $2 and blocked_id = $1),
			exists (select from blocks where player_id = $1 and blocked_id = $2),
			(select count(*) from friendships where player_id = $1),
			(select count(*) from friend_requests where from_id = $1)`, from, to).Scan(&already, &apart, &mine, &count, &open); err != nil {
			return err
		}
		switch {
		case already:
			friends = true
			return nil
		case mine:
			return ErrNotFound
		case apart:
			return nil
		case count >= FriendLimit || open >= FriendLimit:
			return ErrFull
		}
		friends, err = accept(ctx, tx, to, from)
		if err != nil || friends {
			return err
		}
		_, err := tx.Exec(ctx, `insert into friend_requests (from_id, to_id) values ($1, $2) on conflict do nothing`, from, to)
		return err
	})
	return
}

// accept is one statement, and safe to send twice.
func accept(ctx context.Context, tx pgx.Tx, from, to string) (bool, error) {
	tag, err := tx.Exec(ctx, `
		with gone as (delete from friend_requests where from_id = $1 and to_id = $2 returning from_id, to_id)
		insert into friendships (player_id, friend_id)
		select from_id, to_id from gone union all select to_id, from_id from gone
		on conflict do nothing`, from, to)
	return tag.RowsAffected() > 0, err
}

// Accept answers yes to a request. Accepting twice is fine.
func (s *Store) Accept(ctx context.Context, me, from string) error {
	return s.tx(ctx, func(tx pgx.Tx) error {
		if err := lockPair(ctx, tx, me, from); err != nil {
			return err
		}
		ok, err := accept(ctx, tx, from, me)
		if err != nil || ok {
			return err
		}
		if err := tx.QueryRow(ctx, `select exists (select from friendships where player_id = $1 and friend_id = $2)`, me, from).Scan(&ok); err != nil {
			return err
		}
		if !ok {
			return ErrNotFound
		}
		return nil
	})
}

// Ignore hides a request. Whoever asked is not told.
func (s *Store) Ignore(ctx context.Context, me, from string) error {
	_, err := s.db.Exec(ctx, `update friend_requests set ignored = true where from_id = $2 and to_id = $1`, me, from)
	return err
}

func (s *Store) Unfriend(ctx context.Context, me, them string) error {
	_, err := s.db.Exec(ctx, `delete from friendships where (player_id = $1 and friend_id = $2) or (player_id = $2 and friend_id = $1)`, me, them)
	return err
}

func (s *Store) Block(ctx context.Context, me, them string) error {
	return s.tx(ctx, func(tx pgx.Tx) error {
		if err := lockPair(ctx, tx, me, them); err != nil {
			return err
		}
		for _, sql := range []string{
			`insert into blocks (player_id, blocked_id) select $1, $2 where $1::uuid <> $2::uuid on conflict do nothing`,
			`delete from friendships where (player_id = $1 and friend_id = $2) or (player_id = $2 and friend_id = $1)`,
			`delete from friend_requests where (from_id = $1 and to_id = $2) or (from_id = $2 and to_id = $1)`,
		} {
			if _, err := tx.Exec(ctx, sql, me, them); err != nil {
				return err
			}
		}
		return nil
	})
}

func (s *Store) Unblock(ctx context.Context, me, them string) error {
	_, err := s.db.Exec(ctx, `delete from blocks where player_id = $1 and blocked_id = $2`, me, them)
	return err
}

func (s *Store) Report(ctx context.Context, me, them, reason string) error {
	tag, err := s.db.Exec(ctx, `insert into reports (reporter_id, target_id, reason, target_name) select $1, id, $3, name from players where id = $2`, me, them, reason)
	if err == nil && tag.RowsAffected() == 0 {
		err = ErrNotFound
	}
	return err
}

type OpenReport struct {
	ID, Target, NameThen, NameNow, Reason string
	At                                    time.Time
	Others                                int
}

// Reports lists what nobody has looked at yet, oldest first.
func (s *Store) Reports(ctx context.Context) ([]OpenReport, error) {
	rows, _ := s.db.Query(ctx, `select r.id::text, r.target_id::text, r.target_name, p.name, r.reason, r.created_at,
		(select count(*)::int - 1 from reports o where o.target_id = r.target_id)
		from reports r join players p on p.id = r.target_id where r.handled_at is null order by r.created_at limit 100`)
	return pgx.CollectRows(rows, pgx.RowToStructByPos[OpenReport])
}

// Handled closes every open report about a player.
func (s *Store) Handled(ctx context.Context, target string) error {
	_, err := s.db.Exec(ctx, `update reports set handled_at = now() where target_id = $1 and handled_at is null`, target)
	return err
}

// --- results -----------------------------------------------------------------------

type Match struct {
	ID       string
	Started  time.Time
	Ended    time.Time
	Seed     uint64
	Version  int
	Mischief string
	Racers   int
	Receipts any // places instead of names
	Players  []Result
}

type Result struct {
	PlayerID string
	Place    int
	FinishMS *int
	Points   int
	Stats    any
	Hits     map[string]int // player id -> how often
}

// NewMatchID is made when a race starts, so saving it twice changes nothing.
func NewMatchID() string {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	ms := time.Now().UnixMilli()
	for i := range 6 {
		b[i] = byte(ms >> (40 - 8*i))
	}
	b[6], b[8] = b[6]&0x0f|0x70, b[8]&0x3f|0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[:4], b[4:6], b[6:8], b[8:10], b[10:])
}

// SaveMatch writes a finished race and the records between friends, all or
// nothing. It can be sent again safely.
func (s *Store) SaveMatch(ctx context.Context, m Match) error {
	return s.tx(ctx, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `insert into matches (id, started_at, ended_at, track_seed, track_version, mischief, racers, receipts)
			values ($1, $2, $3, $4, $5, $6, $7, $8) on conflict do nothing`,
			m.ID, m.Started, m.Ended, int64(m.Seed), m.Version, m.Mischief, m.Racers, m.Receipts)
		if err != nil || tag.RowsAffected() == 0 {
			return err
		}
		batch := &pgx.Batch{}
		type pair struct {
			a, b Result
		}
		var pairs []pair
		for _, p := range m.Players {
			// Not for someone who deleted their account during the race.
			batch.Queue(`insert into match_players (player_id, started_at, match_id, place, finish_ms, points, stats)
				select $1, $2, $3, $4, $5, $6, $7 where exists (select from players where id = $1)`,
				p.PlayerID, m.Started, m.ID, p.Place, p.FinishMS, p.Points, p.Stats)
			for _, q := range m.Players {
				if p.PlayerID != q.PlayerID {
					pairs = append(pairs, pair{p, q})
				}
			}
		}
		// Always in the same order, so two results cannot wait for each other.
		sort.Slice(pairs, func(i, j int) bool {
			if pairs[i].a.PlayerID != pairs[j].a.PlayerID {
				return pairs[i].a.PlayerID < pairs[j].a.PlayerID
			}
			return pairs[i].b.PlayerID < pairs[j].b.PlayerID
		})
		for _, x := range pairs {
			beat := 0
			if x.a.Place < x.b.Place {
				beat = 1
			}
			batch.Queue(`update friendships set played = played + 1, beat_them = beat_them + $3, hit_them = hit_them + $4
				where player_id = $1 and friend_id = $2`, x.a.PlayerID, x.b.PlayerID, beat, x.a.Hits[x.b.PlayerID])
		}
		return tx.SendBatch(ctx, batch).Close()
	})
}

type Past struct {
	At       time.Time `json:"at"`
	Place    int       `json:"place"`
	Of       int       `json:"of"`
	FinishMS *int      `json:"finish_ms"`
	Points   int       `json:"points"`
	With     []string  `json:"with"`
}

func (s *Store) History(ctx context.Context, id string) ([]Past, error) {
	rows, _ := s.db.Query(ctx, `
		select me.started_at, me.place, m.racers, me.finish_ms, me.points,
			array(select p.name from match_players o join players p on p.id = o.player_id
				where o.match_id = me.match_id and o.started_at = me.started_at and o.player_id <> me.player_id order by o.place)
		from match_players me join matches m on m.id = me.match_id and m.started_at = me.started_at
		where me.player_id = $1 order by me.started_at desc limit 30`, id)
	return pgx.CollectRows(rows, pgx.RowToStructByPos[Past])
}
