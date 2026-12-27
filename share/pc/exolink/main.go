// Orbitals ExoLink for Windows, Linux and Steam Deck: joins a game of Orbitals that runs in your home. It has no game in it.
// The picture is shown by the browser that is already on the computer (its own window, without tabs); this program talks to the game.
package main

import (
	"embed"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

//go:embed ui
var uiFS embed.FS

var version = "0.0.26"

var (
	logMu    sync.Mutex
	logLines []string
)

func note(f string, a ...any) {
	s := time.Now().Format("15:04:05 ") + fmt.Sprintf(f, a...)
	logMu.Lock()
	defer logMu.Unlock()
	logLines = append(logLines, s)
	if len(logLines) > 400 {
		logLines = logLines[len(logLines)-400:]
	}
	fmt.Println(s)
}

// openWindow shows the page in a window of its own, with a browser that can decode the game's picture
func openWindow(u string) {
	var tries [][]string
	switch runtime.GOOS {
	case "windows":
		for _, base := range []string{os.Getenv("ProgramFiles(x86)"), os.Getenv("ProgramFiles"), os.Getenv("LocalAppData")} {
			for _, p := range []string{`Microsoft\Edge\Application\msedge.exe`, `Google\Chrome\Application\chrome.exe`, `BraveSoftware\Brave-Browser\Application\brave.exe`} {
				if f := filepath.Join(base, p); base != "" && exists(f) {
					tries = append(tries, []string{f, "--app=" + u})
				}
			}
		}
		tries = append(tries, []string{"rundll32", "url.dll,FileProtocolHandler", u})
	case "darwin":
		tries = [][]string{{"open", u}}
	default:
		var full []string
		if inGamingMode() {
			full = []string{"--start-fullscreen"}
		}
		for _, b := range []string{"google-chrome", "google-chrome-stable", "microsoft-edge", "brave-browser", "chromium", "chromium-browser"} {
			tries = append(tries, append([]string{b, "--app=" + u}, full...))
		}
		for _, id := range []string{"com.google.Chrome", "com.microsoft.Edge", "com.brave.Browser", "org.chromium.Chromium"} {
			for _, d := range []string{"/var/lib/flatpak/app/", filepath.Join(os.Getenv("HOME"), ".local/share/flatpak/app") + "/"} {
				if exists(d + id) {
					// (/run/udev: without it, a browser installed as a Flatpak sees no controller)
					tries = append(tries, append([]string{"flatpak", "run", "--filesystem=/run/udev:ro", id, "--app=" + u}, full...))
				}
			}
		}
		tries = append(tries, []string{"xdg-open", u})
	}
	for _, t := range tries {
		if p, err := exec.LookPath(t[0]); err == nil {
			c := exec.Command(p, t[1:]...)
			if c.Start() == nil {
				note("window: %s", filepath.Base(p))
				go func() { _ = c.Wait() }()
				return
			}
		}
	}
	note("no browser could be opened; please open %s yourself", u)
}
func exists(p string) bool { _, err := os.Stat(p); return err == nil }

func ownPage(r *http.Request) bool {
	if !strings.HasPrefix(r.Host, "127.0.0.1:") {
		return false
	}
	o := r.Header.Get("Origin")
	if o == "" {
		return r.Method == http.MethodGet && r.Header.Get("Upgrade") == ""
	}
	u, err := url.Parse(o)
	return err == nil && u.Host == r.Host
}

func play(w http.ResponseWriter, r *http.Request) {
	ws, err := wsAccept(w, r)
	if err != nil {
		return
	}
	defer ws.c.Close()
	if code := strings.TrimSpace(r.URL.Query().Get("online")); code != "" {
		playOnline(ws, code)
		return
	}
	port := gamePort
	_, _ = fmt.Sscan(r.URL.Query().Get("port"), &port)
	ip, err := localHost(strings.TrimSpace(r.URL.Query().Get("host")))
	if err != nil {
		ws.closeWith(err.Error())
		return
	}
	l, err := dialGame(ip, port, func(kind byte, parts ...[]byte) {
		if ws.write(2, append([][]byte{{kind}}, parts...)...) != nil {
			ws.c.Close()
		}
	})
	if err != nil {
		note("no connection: %v", err)
		ws.closeWith("no answer from the game")
		return
	}
	note("connected")
	go func() {
		for {
			b, err := ws.read()
			if err != nil || len(b) < 1 || b[0] < 0x10 || b[0] > 0x15 || l.send(b[0], b[1:]) != nil {
				l.close()
				return
			}
		}
	}()
	err = l.run(ip)
	note("the connection ended: %v", err)
	ws.closeWith("the connection to the game ended")
}

// playOnline: the same page, the game at the other player's home
func playOnline(ws *wsConn, code string) {
	l, err := openOnline(code, myKey(), meetingPoint, func(kind byte, parts ...[]byte) {
		if ws.write(2, append([][]byte{{kind}}, parts...)...) != nil {
			ws.c.Close()
		}
	})
	if err != nil {
		note("online: not started: %v", err)
		ws.closeWith(err.Error())
		return
	}
	note("online: looking for the other player")
	go func() {
		for {
			b, err := ws.read()
			if err != nil || len(b) < 1 || b[0] < 0x10 || b[0] > 0x15 || l.send(b[0], b[1:]) != nil {
				l.close()
				return
			}
		}
	}()
	err = l.run()
	note("online: ended: %v", err)
	ws.closeWith(err.Error())
}

var meetingPoint string // tests at home: a meeting point of one's own instead of the public one

func main() {
	flag.StringVar(&meetingPoint, "meeting-point", "", "For tests: address:port of your own meeting point instead of the public one")
	showVer := flag.Bool("version", false, "Print the version and exit")
	noWindow := flag.Bool("no-window", false, "Do not open a window")
	port := flag.Int("port", 0, "Port on this computer (0 = any)")
	flag.Parse()
	if *showVer {
		fmt.Printf("Orbitals ExoLink v%s (%s/%s)\n", version, runtime.GOOS, runtime.GOARCH)
		return
	}
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", *port))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	note("Orbitals ExoLink v%s on %s/%s", version, runtime.GOOS, runtime.GOARCH)
	go cleanUpdate()
	mux := http.NewServeMux()
	file := func(path, kind string) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			b, _ := uiFS.ReadFile(path)
			w.Header().Set("Content-Type", kind)
			w.Header().Set("Cache-Control", "no-store")
			s := strings.ReplaceAll(string(b), "@VERSION@", version)
			if kind[:9] == "text/html" {
				s = strings.Replace(s, "'@STORE@'", string(loadStore()), 1)
				s = strings.Replace(s, "@MYCODE@", myCode(), 1)
			}
			_, _ = w.Write([]byte(s))
		}
	}
	mux.HandleFunc("/{$}", file("ui/index.html", "text/html; charset=utf-8"))
	mux.HandleFunc("/sound.js", file("ui/sound.js", "text/javascript"))
	mux.Handle("/ui/", http.FileServer(http.FS(uiFS)))
	reply := func(w http.ResponseWriter, v any) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux.HandleFunc("/api/find", func(w http.ResponseWriter, r *http.Request) { reply(w, findGames(1200*time.Millisecond)) })
	mux.HandleFunc("/api/note", func(w http.ResponseWriter, r *http.Request) {
		if t := r.URL.Query().Get("t"); r.Method == http.MethodPost && len(t) < 500 {
			note("page: %s", t)
		}
	})
	mux.HandleFunc("/api/quit", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "POST only", 405)
			return
		}
		time.AfterFunc(700*time.Millisecond, func() { os.Exit(0) })
	})
	mux.HandleFunc("/api/steam", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			reply(w, map[string]bool{"show": steamAvailable()})
			return
		}
		t, err := addToSteam()
		if err != nil {
			t = err.Error()
		}
		note("steam: %s", t)
		reply(w, map[string]any{"text": t, "ok": err == nil})
	})
	mux.HandleFunc("/api/update", func(w http.ResponseWriter, r *http.Request) { reply(w, updateAPI(r, restartAs)) })
	mux.HandleFunc("/api/store", func(w http.ResponseWriter, r *http.Request) {
		if b, err := io.ReadAll(io.LimitReader(r.Body, 1<<20)); r.Method == http.MethodPost && err == nil {
			saveStore(b)
		}
	})
	mux.HandleFunc("/api/report", func(w http.ResponseWriter, r *http.Request) {
		logMu.Lock()
		l := append([]string(nil), logLines...)
		logMu.Unlock()
		reply(w, map[string]string{"text": problemReport(l, "")})
	})
	mux.HandleFunc("/play", play)
	// the program ends with its window: the page keeps this connection open
	var alive struct {
		sync.Mutex
		n    int
		last time.Time
	}
	alive.last = time.Now().Add(2 * time.Minute) // (a slow first start of the browser)
	mux.HandleFunc("/alive", func(w http.ResponseWriter, r *http.Request) {
		ws, err := wsAccept(w, r)
		if err != nil {
			return
		}
		alive.Lock()
		alive.n++
		alive.Unlock()
		for err == nil {
			_, err = ws.read()
		}
		ws.c.Close()
		alive.Lock()
		alive.n--
		alive.last = time.Now()
		alive.Unlock()
	})
	if !*noWindow {
		go func() {
			for range time.Tick(time.Second) {
				alive.Lock()
				gone := alive.n == 0 && time.Since(alive.last) > 6*time.Second
				alive.Unlock()
				if gone {
					os.Exit(0)
				}
			}
		}()
		openWindow("http://" + ln.Addr().String() + "/")
	} else {
		fmt.Println("http://" + ln.Addr().String() + "/")
	}
	_ = http.Serve(ln, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !ownPage(r) {
			http.Error(w, "refused", 403)
			return
		}
		mux.ServeHTTP(w, r)
	}))
}
