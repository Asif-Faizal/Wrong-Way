package api

import (
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"encoding/json"
	"testing"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
	"github.com/go-jose/go-jose/v4"

	"github.com/Asif-Faizal/wrong-way/server/signin"
)

// token is what Google would send for somebody, with some claims changed.
func token(t *testing.T, key *rsa.PrivateKey, who string, change m) string {
	claims := m{"iss": "https://accounts.google.com", "aud": "web", "sub": who, "email": "x@example.com",
		"iat": time.Now().Unix(), "exp": time.Now().Add(time.Hour).Unix()}
	for k, v := range change {
		claims[k] = v
	}
	b, err := json.Marshal(claims)
	must(t, err)
	s, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.RS256, Key: key}, nil)
	must(t, err)
	j, err := s.Sign(b)
	must(t, err)
	out, err := j.CompactSerialize()
	must(t, err)
	return out
}

func TestSignIn(t *testing.T) {
	w := setup(t)
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	must(t, err)
	other, err := rsa.GenerateKey(rand.Reader, 2048)
	must(t, err)

	// A guest from before accounts were needed, with a friend.
	guest, friend := w.guest("asif"), w.guest("sam")
	guest.ask("POST", "/v1/friend-requests", m{"player_id": friend.ID}, 200)
	friend.ask("POST", "/v1/friend-requests/"+guest.ID+"/accept", nil, 200)

	keys := &oidc.StaticKeySet{PublicKeys: []crypto.PublicKey{key.Public()}}
	check := &signin.Check{}
	check.Add("google", "https://accounts.google.com", keys, "web", "ios", "")
	check.Add("apple", "https://appleid.apple.com", keys, "app")
	w.api.SignIn = check

	in := func(auth, with, token, name string, want int) m {
		t.Helper()
		return w.do(auth, "POST", "/v1/sign-in", m{"with": with, "token": token, "name": name}, want)
	}
	for why, bad := range map[string]string{
		"nothing":            "",
		"signed by others":   token(t, other, "1", nil),
		"for another app":    token(t, key, "1", m{"aud": "somebody else"}),
		"for no app":         token(t, key, "1", m{"aud": ""}),
		"ran out":            token(t, key, "1", m{"exp": time.Now().Add(-time.Minute).Unix()}),
		"from somebody else": token(t, key, "1", m{"iss": "https://evil.example"}),
		"about nobody":       token(t, key, "", nil),
	} {
		if got := in("", "google", bad, "asif", 400)["error"]; got != "bad_sign_in" {
			t.Fatal(why, got)
		}
	}
	in("", "apple", token(t, key, "1", nil), "asif", 400) // Google's token is not Apple's
	in("", "play_games", token(t, key, "1", nil), "asif", 400)

	// No more playing with only a name. Old guests can still leave.
	w.do("", "POST", "/v1/guest", m{"name": "nobody"}, 403)
	if guest.ask("POST", "/v1/rooms", nil, 403)["error"] != "account" {
		t.Fatal("a guest got a room")
	}
	friend.ask("GET", "/v1/friends", nil, 403)

	// The guest signs in and keeps the friend, without being asked for a name.
	out := in(guest.token, "google", token(t, key, "1", nil), "", 200)
	if out["player"].(m)["id"] != guest.ID {
		t.Fatal("the guest became somebody else", out)
	}
	asif := &phone{world: w, token: out["token"].(string), Player: guest.Player}
	asif.sees("friends", 1)
	asif.ask("POST", "/v1/rooms", nil, 200)

	// Another Google account on that phone does not take the first one over.
	if in(asif.token, "google", token(t, key, "2", nil), "", 200)["new"] != true {
		t.Fatal("a new account took over somebody")
	}
	in("", "google", token(t, key, "2", nil), "fuck", 400)
	raj := in(asif.token, "google", token(t, key, "2", m{"aud": "ios"}), "raj", 200)
	if raj["player"].(m)["id"] == asif.ID || raj["player"].(m)["name"] != "raj" {
		t.Fatal(raj)
	}

	// A second phone is the same player. Signing out is for one phone.
	again := in("", "google", token(t, key, "1", nil), "ignored", 200)
	if p := again["player"].(m); p["id"] != asif.ID || p["name"] != "asif" {
		t.Fatal(p)
	}
	second := again["token"].(string)
	w.do(second, "DELETE", "/v1/sign-in", nil, 200)
	w.do(second, "GET", "/v1/me", nil, 401)
	asif.ask("GET", "/v1/me", nil, 200)

	// Apple's number 1 is somebody else than Google's.
	apple := token(t, key, "1", m{"iss": "https://appleid.apple.com", "aud": "app"})
	if in("", "apple", apple, "", 200)["new"] != true {
		t.Fatal("Apple's number was taken for Google's")
	}

	// Deleting forgets the account as well.
	asif.ask("DELETE", "/v1/me", nil, 200)
	if in("", "google", token(t, key, "1", nil), "", 200)["new"] != true {
		t.Fatal("a deleted player came back")
	}
	friend.ask("DELETE", "/v1/me", nil, 200)
	var left int
	must(t, w.db.QueryRow(context.Background(), `select count(*) from identities`).Scan(&left))
	if left != 1 { // raj
		t.Fatal(left)
	}
}
