// Package ticket lets a web request hand a player to a room server, without
// the two having to talk to each other.
package ticket

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"time"
)

const (
	Fresh = 2 * time.Minute // young enough to open a room with
	life  = 6 * time.Hour   // coming back to a room that is still there
)

type Ticket struct {
	Player string `json:"p"`
	Name   string `json:"n"`
	Room   string `json:"r"`
	Server string `json:"s"`
	At     int64  `json:"at"`
}

func (t Ticket) Fresh(now time.Time) bool { return now.Sub(time.Unix(t.At, 0)) < Fresh }

var ErrBad = errors.New("bad ticket")

func sum(key []byte, body string) []byte {
	m := hmac.New(sha256.New, key)
	m.Write([]byte(body))
	return m.Sum(nil)
}

func Sign(key []byte, t Ticket) string {
	t.At = time.Now().Unix()
	b, _ := json.Marshal(t)
	body := base64.RawURLEncoding.EncodeToString(b)
	return body + "." + base64.RawURLEncoding.EncodeToString(sum(key, body))
}

func Read(key []byte, s string) (t Ticket, err error) {
	body, mac, ok := strings.Cut(s, ".")
	got, err := base64.RawURLEncoding.DecodeString(mac)
	if !ok || err != nil || !hmac.Equal(got, sum(key, body)) {
		return t, ErrBad
	}
	b, err := base64.RawURLEncoding.DecodeString(body)
	if err != nil || json.Unmarshal(b, &t) != nil || time.Since(time.Unix(t.At, 0)) > life {
		return t, ErrBad
	}
	return t, nil
}
