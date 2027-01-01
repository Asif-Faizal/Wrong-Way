// Package pages is the few web pages of the service: invites, the rules, and
// the browser version of the game.
package pages

import (
	"crypto/sha256"
	"embed"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"html/template"
	"io/fs"
	"mime"
	"net/http"
	"net/url"
	"path"
	"regexp"
	"strings"
)

const appID = "com.ragebaitlabs.wrong_way"

//go:embed html
var html embed.FS

type Config struct {
	Base         string
	Accounts     bool   // playing takes a Google or Apple account
	Contact      string // an email address, shown on the pages that need one
	Certificates string // SHA-256 of the app's signing keys, for links that open the app
	Store        string // the store page, once there is one
	Google       string // from Google Search Console, to show whose site this is
}

type file struct {
	body   []byte
	tag    string
	packed bool
}

type site struct {
	Config
	pages *template.Template
	files map[string]file
}

var tag = regexp.MustCompile(`content="([^"]+)"`)

func New(web fs.FS, c Config) (http.Handler, error) {
	t, err := template.ParseFS(html, "html/*.html")
	if err != nil {
		return nil, err
	}
	// People paste the whole tag that Google shows them.
	if m := tag.FindStringSubmatch(c.Google); m != nil {
		c.Google = m[1]
	}
	s := &site{Config: c, pages: t, files: map[string]file{}}
	root, err := fs.Sub(web, "web")
	if err != nil {
		return nil, err
	}
	// The browser build. Big files are stored compressed.
	err = fs.WalkDir(root, ".", func(name string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() || name == ".gitignore" {
			return err
		}
		b, err := fs.ReadFile(root, name)
		sum := sha256.Sum256(b)
		plain := strings.TrimSuffix(name, ".gz")
		s.files["/play/"+plain] = file{b, `"` + hex.EncodeToString(sum[:8]) + `"`, plain != name}
		return err
	})
	return s, err
}

var code = regexp.MustCompile(`^/r/([A-Za-z]{5})/?$`)

// With or without a slash at the end: people type both into forms.
var text = regexp.MustCompile(`^/(privacy|terms|delete)/?$`)

func (s *site) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	switch p := r.URL.Path; {
	case p == "/":
		s.page(w, "home", "")
	case code.MatchString(p):
		s.page(w, "invite", strings.ToUpper(code.FindStringSubmatch(p)[1]))
	case text.MatchString(p):
		s.page(w, strings.Trim(p, "/"), "")
	case p == "/play":
		http.Redirect(w, r, "/play/"+strings.TrimSuffix("?"+r.URL.RawQuery, "?"), http.StatusFound)
	case p == "/.well-known/assetlinks.json" && s.Certificates != "":
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode([]any{map[string]any{"relation": []string{"delegate_permission/common.handle_all_urls"},
			"target": map[string]any{"namespace": "android_app", "package_name": appID, "sha256_cert_fingerprints": strings.Split(s.Certificates, ",")}}})
	default:
		s.file(w, r, p)
	}
}

func (s *site) page(w http.ResponseWriter, name, code string) {
	h := w.Header()
	h.Set("Content-Type", "text/html; charset=utf-8")
	h.Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
	h.Set("Referrer-Policy", "no-referrer")
	_, web := s.files["/play/index.html"]
	// While the server is somebody's own computer the app cannot know where it is.
	local, where := strings.HasPrefix(s.Base, "http://"), ""
	if local {
		where = "?server=" + url.QueryEscape(s.Base)
	}
	s.pages.ExecuteTemplate(w, name+".html", map[string]any{"Code": code, "Contact": s.Contact, "Accounts": s.Accounts, "Store": s.Store, "Google": s.Google, "Web": web, "Local": local,
		"App": template.URL("intent://r/" + code + where + "#Intent;scheme=wrongway;package=" + appID + ";end")})
}

func (s *site) file(w http.ResponseWriter, r *http.Request, name string) {
	if name == "/play/" {
		name = "/play/index.html"
	}
	f, ok := s.files[name]
	if !ok {
		http.NotFound(w, r)
		return
	}
	h := w.Header()
	h.Set("ETag", f.tag)
	h.Set("Cache-Control", "no-cache")
	h.Set("X-Content-Type-Options", "nosniff")
	// Google's sign-in window has to be able to answer the game's page.
	h.Set("Cross-Origin-Opener-Policy", "same-origin-allow-popups")
	if r.Header.Get("If-None-Match") == f.tag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	kind := mime.TypeByExtension(path.Ext(name))
	if strings.HasSuffix(name, ".wasm") {
		kind = "application/wasm"
	} else if kind == "" {
		kind = "application/octet-stream"
	}
	h.Set("Content-Type", kind)
	if f.packed {
		h.Set("Content-Encoding", "gzip")
	}
	h.Set("Content-Length", fmt.Sprint(len(f.body)))
	w.Write(f.body)
}
