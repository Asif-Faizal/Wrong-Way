package pages

import (
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
)

// Google reads these pages before it shows the game's name when people sign in.
func TestPagesForGoogle(t *testing.T) {
	web := fstest.MapFS{"web/index.html": {Data: []byte("game")}}
	s, err := New(web, Config{Base: "https://example.com", Accounts: true, Contact: "us@example.com", Verify: "abc_1-2"})
	if err != nil {
		t.Fatal(err)
	}
	for path, want := range map[string][]string{
		"/":        {"<h1>Wrong Way</h1>", "is a game", `href="/privacy"`, `<meta name="google-site-verification" content="abc_1-2">`},
		"/privacy": {"Wrong Way privacy policy", "What we get from Google", "How it is protected", "How long", "us@example.com"},
		"/terms":   {"the rules"},
		"/delete":  {"delete my account"},
	} {
		w := httptest.NewRecorder()
		s.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		body := w.Body.String()
		if w.Code != 200 || !strings.HasSuffix(strings.TrimSpace(body), "</html>") {
			t.Errorf("%s: %d, or not whole", path, w.Code)
		}
		for _, text := range want {
			if !strings.Contains(body, text) {
				t.Errorf("%s does not say %q", path, text)
			}
		}
	}
}
