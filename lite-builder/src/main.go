package main

import (
	"embed"
	"encoding/json"
	"flag"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"runtime"
	"sync"
)

//go:embed ui
var uiFS embed.FS

var version = "0.0.21"

type buildState struct {
	mu      sync.Mutex
	Running bool     `json:"running"`
	Done    bool     `json:"done"`
	Error   string   `json:"error,omitempty"`
	Output  string   `json:"output,omitempty"`
	Logs    []string `json:"logs"`
}

func (s *buildState) appendLog(line string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.Logs = append(s.Logs, line)
}

func openBrowser(url string) {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", url)
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", url)
	default:
		cmd = exec.Command("xdg-open", url)
	}
	_ = cmd.Start()
}

func main() {
	showVer := flag.Bool("version", false, "Print version and exit")
	cliMode := flag.Bool("cli", false, "Run headless CLI build instead of web UI")
	noBrowser := flag.Bool("no-browser", false, "Do not auto-open browser")
	port := flag.Int("port", 0, "Loopback TCP port (0 = ephemeral)")
	nupPath := flag.String("nup", "", "Path to your legally dumped Orbitals .nup file")
	target := flag.String("target", "android", "CLI target: android | ios | windows | linux | android-source | ios-bundle")
	outDir := flag.String("out", "", "Output directory")
	flag.Parse()

	if *showVer {
		fmt.Printf("IgnitionDread ExoLink Builder v%s (%s/%s)\n", version, runtime.GOOS, runtime.GOARCH)
		return
	}

	if *cliMode {
		if *nupPath == "" {
			fmt.Fprintln(os.Stderr, "Error: --nup <path-to-orbitals.nup> is required.")
			os.Exit(2)
		}
		summary, err := ValidateNUP(*nupPath)
		if err != nil {
			fmt.Fprintf(os.Stderr, "Error: invalid .nup archive: %v\n", err)
			os.Exit(1)
		}
		fmt.Printf("This is Orbitals (%s, %d files, %d MB)\n", summary.TitleID, summary.FileCount, summary.SizeBytes/(1024*1024))
		switch *target {
		case "android":
			out, err := SignPrebuiltLite(*nupPath, *outDir, func(l string) { fmt.Println(l) })
			if err != nil {
				fmt.Fprintf(os.Stderr, "Error: %v\n", err)
				os.Exit(1)
			}
			fmt.Println("SUCCESS:", out)
		case "android-source":
			out, err := BuildAndroidLite(*nupPath, *outDir, func(l string) { fmt.Println(l) })
			if err != nil {
				fmt.Fprintf(os.Stderr, "Error: %v\n", err)
				os.Exit(1)
			}
			fmt.Println("SUCCESS:", out)
		case "ios", "windows", "linux":
			out, err := UnlockReady(*target, *nupPath, *outDir, func(l string) { fmt.Println(l) })
			if err != nil {
				fmt.Fprintf(os.Stderr, "Error: %v\n", err)
				os.Exit(1)
			}
			fmt.Println("SUCCESS:", out)
		case "ios-bundle":
			out, err := PackageIOSLiteBundle(*nupPath, *outDir, func(l string) { fmt.Println(l) })
			if err != nil {
				fmt.Fprintf(os.Stderr, "Error: %v\n", err)
				os.Exit(1)
			}
			fmt.Println("SUCCESS:", out)
		default:
			fmt.Fprintf(os.Stderr, "Error: unknown target %q (use android, ios, windows or linux)\n", *target)
			os.Exit(2)
		}
		return
	}

	state := &buildState{}
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		data, err := uiFS.ReadFile("ui/index.html")
		if err != nil {
			http.Error(w, "UI missing", 500)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write(data)
	})
	mux.Handle("/ui/", http.FileServer(http.FS(uiFS)))
	mux.HandleFunc("/api/info", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"version": version,
			"env":     CheckEnv(),
		})
	})
	mux.HandleFunc("/api/validate-nup", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "POST required", 405)
			return
		}
		var req struct {
			Path string `json:"path"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		sum, err := ValidateNUP(req.Path)
		w.Header().Set("Content-Type", "application/json")
		if err != nil {
			w.WriteHeader(400)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": err.Error()})
			return
		}
		_ = json.NewEncoder(w).Encode(sum)
	})
	mux.HandleFunc("/api/build", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "POST required", 405)
			return
		}
		var req struct {
			Nup    string `json:"nup"`
			Target string `json:"target"`
			Out    string `json:"out"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		if _, err := ValidateNUP(req.Nup); err != nil {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(400)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": err.Error()})
			return
		}
		state.mu.Lock()
		if state.Running {
			state.mu.Unlock()
			http.Error(w, "Build already running", 409)
			return
		}
		state.Running = true
		state.Done = false
		state.Error = ""
		state.Output = ""
		state.Logs = []string{"Starting the ExoLink build (" + req.Target + ")..."}
		state.mu.Unlock()

		go func() {
			var out string
			var err error
			switch req.Target {
			case "ios", "windows", "linux":
				out, err = UnlockReady(req.Target, req.Nup, req.Out, state.appendLog)
			case "ios-bundle":
				out, err = PackageIOSLiteBundle(req.Nup, req.Out, state.appendLog)
			case "android-source":
				out, err = BuildAndroidLite(req.Nup, req.Out, state.appendLog)
			default:
				out, err = SignPrebuiltLite(req.Nup, req.Out, state.appendLog)
			}
			state.mu.Lock()
			state.Running = false
			state.Done = true
			if err != nil {
				state.Error = err.Error()
			} else {
				state.Output = out
			}
			state.mu.Unlock()
		}()
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{"status": "started"})
	})
	mux.HandleFunc("/api/status", func(w http.ResponseWriter, r *http.Request) {
		state.mu.Lock()
		defer state.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(state)
	})

	reply := func(w http.ResponseWriter, v any, err error) {
		w.Header().Set("Content-Type", "application/json")
		if err != nil {
			w.WriteHeader(400)
			v = map[string]string{"error": err.Error()}
		}
		_ = json.NewEncoder(w).Encode(v)
	}
	mux.HandleFunc("/api/report", func(w http.ResponseWriter, r *http.Request) {
		state.mu.Lock()
		t := problemReport(state.Logs, state.Error)
		state.mu.Unlock()
		reply(w, map[string]string{"text": t}, nil)
	})
	mux.HandleFunc("/api/find", func(w http.ResponseWriter, r *http.Request) { reply(w, map[string]any{"files": findNups()}, nil) })
	mux.HandleFunc("/api/pick", func(w http.ResponseWriter, r *http.Request) {
		p, err := pickFile()
		reply(w, map[string]string{"path": p}, err)
	})
	mux.HandleFunc("/api/open", func(w http.ResponseWriter, r *http.Request) { // only the file just made
		state.mu.Lock()
		out := state.Output
		state.mu.Unlock()
		if out == "" {
			reply(w, nil, fmt.Errorf("nothing made yet"))
			return
		}
		reply(w, map[string]string{"status": "ok"}, openFolder(out))
	})
	guarded := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !ownPage(r) {
			http.Error(w, "refused", 403)
			return
		}
		mux.ServeHTTP(w, r)
	})

	addr := fmt.Sprintf("127.0.0.1:%d", *port)
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		fmt.Fprintf(os.Stderr, "Failed to bind %s: %v\n", addr, err)
		os.Exit(1)
	}
	url := fmt.Sprintf("http://%s/", ln.Addr().String())
	fmt.Printf("IgnitionDread ExoLink Builder v%s listening at %s\n", version, url)
	if !*noBrowser {
		openBrowser(url)
	}
	if err := http.Serve(ln, guarded); err != nil {
		fmt.Fprintf(os.Stderr, "Server stopped: %v\n", err)
	}
}
