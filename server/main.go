// The rough race server. One program: it serves the game page to phones on
// the same Wi-Fi and runs the rooms.
package main

import (
	"context"
	"crypto/sha256"
	"embed"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"mime"
	"net"
	"net/http"
	"os"
	"path"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
	"github.com/skip2/go-qrcode"

	"github.com/Asif-Faizal/wrong-way/server/room"
)

//go:embed all:web
var web embed.FS

type server struct {
	url  string
	log  func(any)
	mu   sync.Mutex
	open map[string]*room.Room
}

func (s *server) room(code string) *room.Room {
	s.mu.Lock()
	defer s.mu.Unlock()
	if code != "" {
		return s.open[strings.ToUpper(code)]
	}
	for {
		code = room.NewCode()
		if s.open[code] == nil {
			break
		}
	}
	r := room.New(code, s.url+"/?room="+code, s.log, func() {
		s.mu.Lock()
		delete(s.open, code)
		s.mu.Unlock()
	})
	s.open[code] = r
	return r
}

// phone is one connected browser.
type phone struct {
	out    chan []byte
	cancel context.CancelFunc
}

func (p *phone) Send(b []byte) {
	select {
	case p.out <- b:
	default:
		p.cancel() // too far behind to catch up
	}
}

func (p *phone) Close() { p.cancel() }

func (s *server) socket(w http.ResponseWriter, req *http.Request) {
	ws, err := websocket.Accept(w, req, nil)
	if err != nil {
		return
	}
	ws.SetReadLimit(4 << 10)
	ctx, cancel := context.WithCancel(context.Background())
	p := &phone{out: make(chan []byte, 256), cancel: cancel}
	defer ws.CloseNow()
	defer cancel()
	go func() {
		defer cancel()
		for {
			select {
			case b := <-p.out:
				wctx, done := context.WithTimeout(ctx, 5*time.Second)
				err := ws.Write(wctx, websocket.MessageText, b)
				done()
				if err != nil {
					return
				}
			case <-ctx.Done():
				return
			}
		}
	}()
	var in *room.Room
	defer func() {
		if in != nil {
			in.Gone(p)
		}
	}()
	for {
		// Phones ping every few seconds, so silence means the phone is gone.
		rctx, done := context.WithTimeout(ctx, 15*time.Second)
		_, b, err := ws.Read(rctx)
		done()
		if err != nil {
			return
		}
		var m room.In
		if json.Unmarshal(b, &m) != nil {
			continue
		}
		if m.T == "join" && in == nil {
			r := s.room(m.Code)
			if r == nil || !r.Tell(p, m) {
				p.Send([]byte(`{"t":"no","why":"no such room. check the letters."}`))
				continue
			}
			in = r
		} else if in != nil {
			in.Tell(p, m)
		}
	}
}

// files serves the embedded page. Big files are stored compressed.
func files() http.Handler {
	type file struct {
		body   []byte
		tag    string
		packed bool
	}
	all := map[string]file{}
	root, _ := fs.Sub(web, "web")
	err := fs.WalkDir(root, ".", func(name string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		b, err := fs.ReadFile(root, name)
		sum := sha256.Sum256(b)
		plain := strings.TrimSuffix(name, ".gz")
		all["/"+plain] = file{b, `"` + hex.EncodeToString(sum[:8]) + `"`, plain != name}
		return err
	})
	if err != nil {
		log.Fatal(err)
	}
	return http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		name := req.URL.Path
		if name == "/" {
			name = "/index.html"
		}
		f, ok := all[name]
		if !ok {
			http.NotFound(w, req)
			return
		}
		h := w.Header()
		h.Set("ETag", f.tag)
		h.Set("Cache-Control", "no-cache")
		if req.Header.Get("If-None-Match") == f.tag {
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
	})
}

// wifiAddress is how other devices on the network reach this computer.
func wifiAddress() string {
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

func main() {
	port := flag.Int("port", 8080, "port to listen on")
	url := flag.String("url", "", "address phones should use, if the guess is wrong")
	logTo := flag.String("log", "races.jsonl", "file for one line per race")
	flag.Parse()
	if *url == "" {
		*url = fmt.Sprintf("http://%s:%d", wifiAddress(), *port)
	}
	var mu sync.Mutex
	s := &server{url: strings.TrimSuffix(*url, "/"), open: map[string]*room.Room{}, log: func(v any) {
		mu.Lock()
		defer mu.Unlock()
		f, err := os.OpenFile(*logTo, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
		if err != nil {
			log.Print(err)
			return
		}
		defer f.Close()
		json.NewEncoder(f).Encode(v)
	}}
	mux := http.NewServeMux()
	mux.HandleFunc("/ws", s.socket)
	mux.HandleFunc("/qr", func(w http.ResponseWriter, req *http.Request) {
		png, err := qrcode.Encode(s.url+"/?room="+req.URL.Query().Get("room"), qrcode.Medium, 360)
		if err != nil {
			http.Error(w, "no", http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "image/png")
		w.Write(png)
	})
	mux.Handle("/", files())
	fmt.Printf("\n  wrong way, the rough race\n\n  open this on every phone, on the same Wi-Fi:\n\n      %s\n\n  Ctrl+C stops it.\n\n", s.url)
	log.Fatal(http.ListenAndServe(fmt.Sprintf(":%d", *port), mux))
}
