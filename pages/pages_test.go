package pages

import (
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
)

func get(t *testing.T, c Config, path string) string {
	t.Helper()
	h, err := New(fstest.MapFS{"web/index.html": {Data: []byte("game")}}, c)
	if err != nil {
		t.Fatal(err)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
	if w.Code != 200 || !strings.Contains(w.Body.String(), "</html>") {
		t.Fatalf("%s: %d, or cut off:\n%s", path, w.Code, w.Body)
	}
	return w.Body.String()
}

// What Google looks for before it shows the game's name when somebody signs in.
func TestGoogleBranding(t *testing.T) {
	for _, v := range []string{"abc_1-2", `<meta name="google-site-verification" content="abc_1-2" />`} {
		c := Config{Accounts: true, Contact: "hi@example.com", Google: v}
		for _, want := range []string{`<meta name="google-site-verification" content="abc_1-2">`, "<title>Wrong Way</title>", "<h1>Wrong Way</h1>", `href="/privacy"`, "Sign in with Google"} {
			if !strings.Contains(get(t, c, "/"), want) {
				t.Errorf("home has no %s", want)
			}
		}
	}
	p := get(t, Config{Accounts: true, Contact: "hi@example.com"}, "/privacy")
	for _, want := range []string{"Wrong Way", "email address", "Neon", "mailto:hi@example.com", "How to delete it"} {
		if !strings.Contains(p, want) {
			t.Errorf("privacy has no %s", want)
		}
	}
}

func TestPages(t *testing.T) {
	for _, p := range []string{"/", "/privacy", "/privacy/", "/terms", "/terms/", "/delete", "/delete/", "/r/ABCDE"} {
		if strings.Contains(get(t, Config{}, p), "google-site") {
			t.Errorf("%s has an empty Google tag", p)
		}
		get(t, Config{Accounts: true, Contact: "hi@example.com"}, p)
	}
}
