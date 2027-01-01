// The Wrong Way multiplayer server. One program with two jobs: "api" answers
// web requests, "room" runs the races. By default it does both.
//
//	wrong-way-server                  a whole service on this computer
//	wrong-way-server admin ...        look at reports, reset a name
//	wrong-way-server load ...         see how much a server can take
//
// Settings are environment variables. docs/multiplayer.md lists them.
package main

import (
	"cmp"
	"context"
	"embed"
	"errors"
	"fmt"
	"log"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/skip2/go-qrcode"

	"github.com/Asif-Faizal/wrong-way/server/api"
	"github.com/Asif-Faizal/wrong-way/server/directory"
	"github.com/Asif-Faizal/wrong-way/server/pages"
	"github.com/Asif-Faizal/wrong-way/server/play"
	"github.com/Asif-Faizal/wrong-way/server/signin"
	"github.com/Asif-Faizal/wrong-way/server/store"
)

// web is the browser build of the app, made by tools/build.sh.
//
//go:embed all:web
var web embed.FS

func env(name, otherwise string) string { return cmp.Or(os.Getenv(name), otherwise) }

func main() {
	log.SetFlags(log.Ltime)
	var err error
	switch arg := append(os.Args, "")[1]; arg {
	case "":
		err = serve()
	case "admin":
		err = admin(os.Args[2:])
	case "load":
		err = load(os.Args[2:])
	default:
		err = fmt.Errorf("unknown command %q. use admin, load, or nothing", arg)
	}
	if err != nil {
		log.Fatal(err)
	}
}

func serve() error {
	role := env("ROLE", "all")
	if role != "all" && role != "api" && role != "room" {
		return fmt.Errorf("ROLE is all, api or room, not %q", role)
	}
	port, err := strconv.Atoi(env("PORT", "8080"))
	if err != nil {
		return err
	}
	// Render says itself where a service can be found.
	base := strings.TrimSuffix(env("PUBLIC_URL", os.Getenv("RENDER_EXTERNAL_URL")), "/")
	database, secret, valkey := os.Getenv("DATABASE_URL"), os.Getenv("SECRET"), os.Getenv("VALKEY_URL")
	local := database == ""
	stopDatabase := func() error { return nil }
	if local {
		dir, err := localFolder()
		if err != nil {
			return err
		}
		if secret, err = localSecret(dir); err != nil {
			return err
		}
		if database, stopDatabase, err = localDatabase(dir, secret); err != nil {
			return fmt.Errorf("the database did not start (see %s/database.log): %w", dir, err)
		}
		defer func() {
			if err := stopDatabase(); err != nil {
				slog.Error("the database did not stop", "err", err)
			}
		}()
		base = cmp.Or(base, fmt.Sprintf("http://%s:%d", wifiAddress(), port))
	}
	if len(secret) < 32 {
		return errors.New("SECRET must be at least 32 characters. make one with: openssl rand -hex 32")
	}
	if role != "all" && valkey == "" {
		return errors.New("separate api and room servers need VALKEY_URL to find each other")
	}

	ctx := context.Background()
	db, err := store.Open(ctx, database)
	if err != nil {
		return err
	}
	defer db.Close()
	if err := db.Migrate(ctx); err != nil {
		return err
	}
	if err := db.Tidy(ctx, time.Now()); err != nil {
		return err
	}
	go func() {
		for range time.Tick(12 * time.Hour) {
			if err := db.Tidy(ctx, time.Now()); err != nil {
				slog.Error("tidying up failed", "err", err)
			}
		}
	}()
	var dir directory.Directory = directory.NewMemory()
	if valkey != "" {
		if dir, err = directory.NewValkey(valkey); err != nil {
			return err
		}
	}

	proxy := os.Getenv("TRUST_PROXY") == "1"
	minApp, _ := strconv.Atoi(env("MIN_APP", "13"))
	perAddress, _ := strconv.Atoi(env("MAX_PER_ADDRESS", "200"))
	host := &play.Host{PerAddress: perAddress, ID: env("SERVER_ID", hostname()), URL: os.Getenv("ROOM_URL"), Dir: dir, Key: []byte(secret), Save: db.SaveMatch, TrustProxy: proxy,
		Link: func(code string) string { return base + "/r/" + code }}
	if host.URL == "" && base != "" {
		host.URL = "ws" + strings.TrimPrefix(base, "http") + "/v1/play"
	}
	// A server at home is for the people on one Wi-Fi. A name is enough there,
	// and Google would not sign anyone in to such an address.
	accounts := &signin.Check{}
	if !local {
		accounts = signin.New(ctx)
	}
	if accounts.Needed() {
		minApp = max(minApp, 17) // older apps cannot sign in
	}
	mux := http.NewServeMux()
	if role != "room" {
		(&api.API{Store: db, Dir: dir, SignIn: accounts, Key: []byte(secret), MinApp: minApp, Base: base, TrustProxy: proxy}).Routes(mux)
		site, err := pages.New(web, pages.Config{Base: base, Accounts: accounts.Needed(), Contact: os.Getenv("CONTACT"), Certificates: os.Getenv("APP_CERTIFICATES"), Store: os.Getenv("STORE_URL"), Verify: os.Getenv("GOOGLE_SITE_VERIFICATION")})
		if err != nil {
			return err
		}
		mux.Handle("GET /", site)
	}
	if role != "api" {
		if err := host.Start(ctx); err != nil {
			return err
		}
		mux.Handle("GET /v1/play", host)
	}
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		ctx, done := context.WithTimeout(r.Context(), 3*time.Second)
		defer done()
		if err := errors.Join(db.Ping(ctx), dir.Ping(ctx)); err != nil {
			slog.Error("not healthy", "err", err)
			http.Error(w, "not well", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintln(w, "ok")
	})
	// On its own port, so that it is never open to the internet by accident.
	if at := os.Getenv("METRICS_ADDR"); at != "" {
		m := http.NewServeMux()
		m.HandleFunc("GET /metrics", func(w http.ResponseWriter, _ *http.Request) { host.Metrics(w) })
		go func() { log.Print(http.ListenAndServe(at, m)) }()
	}

	srv := &http.Server{Addr: fmt.Sprint(":", port), Handler: mux, ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 2 * time.Minute}
	failed := make(chan error, 1)
	go func() { failed <- srv.ListenAndServe() }()
	if local {
		hello(base)
	} else {
		slog.Info("ready", "role", role, "port", port, "server", host.ID)
	}

	stop := make(chan os.Signal, 2)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM, syscall.SIGHUP)
	select {
	case err := <-failed:
		return err
	case <-stop:
	}
	drain, done := context.WithTimeout(ctx, 10*time.Minute)
	defer done()
	go func() { // a second Ctrl+C means now
		<-stop
		done()
	}()
	if role != "api" {
		if n := host.Stats.Rooms.Load(); n > 0 {
			log.Printf("finishing the races in %d rooms. Ctrl+C again stops now.", n)
		}
		host.Drain(drain)
	}
	quit, end := context.WithTimeout(ctx, 5*time.Second)
	defer end()
	srv.Shutdown(quit)
	return nil
}

func hostname() string {
	name, err := os.Hostname()
	if err != nil {
		return "server"
	}
	return name
}

func hello(url string) {
	fmt.Printf("\n  wrong way, with friends\n\n  on every phone on this Wi-Fi, open\n\n      %s\n\n  or scan this:\n\n", url)
	if q, err := qrcode.New(url, qrcode.Low); err == nil {
		fmt.Println(q.ToSmallString(false))
	}
	fmt.Print("  Ctrl+C stops it.\n\n")
}

// --- reports and names -------------------------------------------------------------

func admin(args []string) error {
	ctx := context.Background()
	database := os.Getenv("DATABASE_URL")
	if database == "" {
		dir, err := localFolder()
		if err != nil {
			return err
		}
		secret, err := localSecret(dir)
		if err != nil {
			return err
		}
		stop := func() error { return nil }
		if database, stop, err = localDatabase(dir, secret); err != nil {
			return err
		}
		defer stop()
	}
	db, err := store.Open(ctx, database)
	if err != nil {
		return err
	}
	defer db.Close()
	args = append(args, "", "")
	switch what, id := args[0], args[1]; {
	case what == "reports":
		list, err := db.Reports(ctx)
		for _, r := range list {
			fmt.Printf("%s  %s  %q (now %q)  %s, %d other reports\n", r.At.Local().Format(time.DateTime), r.Target, r.NameThen, r.NameNow, r.Reason, r.Others)
		}
		if err == nil && len(list) == 0 {
			fmt.Println("no open reports.")
		}
		return err
	case what == "reset-name" && id != "":
		if err := db.Rename(ctx, id, "nobody"); err != nil {
			return err
		}
		return db.Handled(ctx, id)
	case what == "done" && id != "":
		return db.Handled(ctx, id)
	case what == "delete" && id != "":
		return db.Delete(ctx, id)
	}
	return errors.New("admin reports | reset-name PLAYER | done PLAYER | delete PLAYER")
}
