package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"

	embedded "github.com/fergusstrange/embedded-postgres"
	"github.com/jackc/pgx/v5"
)

// Without DATABASE_URL the program is a whole service on one computer: it
// brings its own PostgreSQL and keeps everything in one folder.

const (
	localPort    = 15418
	localVersion = "18.3.0"
)

func localFolder() (string, error) {
	if dir := os.Getenv("DATA_DIR"); dir != "" {
		return filepath.Abs(dir)
	}
	home, err := os.UserHomeDir()
	return filepath.Join(home, "wrong-way-data"), err
}

// localSecret is made once, so sign-ins and tickets survive a restart.
func localSecret(dir string) (string, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return "", err
	}
	path := filepath.Join(dir, "secret")
	if b, err := os.ReadFile(path); err == nil && len(b) >= 32 {
		return strings.TrimSpace(string(b)), nil
	} else if err != nil && !errors.Is(err, os.ErrNotExist) {
		return "", err
	}
	b := make([]byte, 24)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	secret := hex.EncodeToString(b)
	return secret, os.WriteFile(path, []byte(secret), 0o600)
}

func localDatabase(dir, password string) (url string, stop func() error, err error) {
	url = fmt.Sprintf("postgres://wrongway:%s@127.0.0.1:%d/wrongway?sslmode=disable", password, localPort)
	// Still there from a window that was closed the hard way.
	ctx, done := context.WithTimeout(context.Background(), 2*time.Second)
	defer done()
	if c, err := pgx.Connect(ctx, url); err == nil {
		c.Close(ctx)
		return url, func() error { return nil }, nil
	}
	fmt.Println("  starting the database.")
	logs, err := os.Create(filepath.Join(dir, "database.log"))
	if err != nil {
		return "", nil, err
	}
	// It comes with the program. If it does not, it is downloaded.
	kept := filepath.Join(dir, "download")
	if exe, err := os.Executable(); err == nil {
		beside := filepath.Join(filepath.Dir(exe), "database")
		if found, _ := filepath.Glob(filepath.Join(beside, "*-"+localVersion+".txz")); len(found) > 0 {
			kept = beside
		}
	}
	db := embedded.NewDatabase(embedded.DefaultConfig().Version(localVersion).Port(localPort).
		Username("wrongway").Password(password).Database("wrongway").
		RuntimePath(filepath.Join(dir, "postgres")).DataPath(filepath.Join(dir, "database")).CachePath(kept).
		StartTimeout(time.Minute).Logger(io.Writer(logs)))
	return url, db.Stop, db.Start()
}

// wifiAddress is how other devices on the network reach this computer.
func wifiAddress() string {
	// The one this computer would use to reach the internet. Nothing is sent.
	if c, err := net.Dial("udp", "192.0.2.1:9"); err == nil {
		defer c.Close()
		if at := c.LocalAddr().(*net.UDPAddr).IP; at.To4() != nil && at.IsPrivate() {
			return at.String()
		}
	}
	addrs, _ := net.InterfaceAddrs()
	best := "localhost"
	for _, a := range addrs {
		ip, ok := a.(*net.IPNet)
		if !ok || ip.IP.To4() == nil || !ip.IP.IsPrivate() {
			continue
		}
		if best == "localhost" || strings.HasPrefix(ip.IP.String(), "192.168.") {
			best = ip.IP.String()
		}
	}
	return best
}
