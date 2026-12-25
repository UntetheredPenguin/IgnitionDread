// The update button: asks the project's release page for a newer ExoLink, and only when the button is pressed. Nothing is contacted before that.
// update.json names the newest version and its files; it is signed, and the signature is checked before anything in it is read. A file is only used when its size and
// checksum are the ones named there. The files are locked: only an ExoLink made with the player's own game file has the key (updateLock).
package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"
)

// set when the app is made; a copy built from the source alone has no updateLock and offers no update
var (
	updateBase = "https://github.com/UntetheredPenguin/IgnitionDread/releases"
	updatePub  = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEXR7i+rM8IJ04OQ9LnAjIcokyFu5wX6WFKTDJyIgsEdAaqdVCcx686voi8whMueoHF+ryBiATC3VAiCiAwhGIgw=="
	updateLock = ""
)

const updateMagic = "EXOU1\n"

type updateFile struct {
	Name   string `json:"name"`
	Size   int64  `json:"size"`
	Sha256 string `json:"sha256"`
}
type updateInfo struct {
	Format  int                   `json:"format"`
	Version string                `json:"version"`
	Notes   string                `json:"notes"`
	Files   map[string]updateFile `json:"files"`
}

var (
	errUnverified = errors.New("The update could not be verified and was not installed.")
	errNoAnswer   = errors.New("The release page could not be reached. Please check your internet connection and try again.")
	versionForm   = regexp.MustCompile(`^\d{1,4}(\.\d{1,4}){1,3}$`)
	nameForm      = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$`)
	updateMu      sync.Mutex // one check or update at a time
)

// newer: is a a higher version than b? Compared number by number
func newer(a, b string) bool {
	x, y := strings.Split(a, "."), strings.Split(b, ".")
	for i := 0; i < len(x) || i < len(y); i++ {
		var p, q int
		if i < len(x) {
			p, _ = strconv.Atoi(x[i])
		}
		if i < len(y) {
			q, _ = strconv.Atoi(y[i])
		}
		if p != q {
			return p > q
		}
	}
	return false
}

func updateGet(path string, limit int64, wait time.Duration) ([]byte, error) {
	c := &http.Client{Timeout: wait, CheckRedirect: func(r *http.Request, via []*http.Request) error {
		if len(via) > 5 || r.URL.Scheme != via[0].URL.Scheme { // (never from https to http)
			return errors.New("refused redirect")
		}
		return nil
	}}
	q, err := http.NewRequest(http.MethodGet, updateBase+path, nil)
	if err != nil {
		return nil, err
	}
	q.Header.Set("User-Agent", "ExoLink")
	r, err := c.Do(q)
	if err != nil {
		var u *url.Error
		if errors.As(err, &u) {
			err = u.Err // (without the address)
		}
		return nil, err
	}
	defer r.Body.Close()
	if r.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("answer %d", r.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(r.Body, limit+1))
	if err == nil && int64(len(b)) > limit {
		err = errors.New("too large")
	}
	return b, err
}

func checkUpdate() (*updateInfo, error) {
	b, err := updateGet("/latest/download/update.json", 64<<10, 20*time.Second)
	if err != nil {
		note("update: %v", err)
		return nil, errNoAnswer
	}
	s, err := updateGet("/latest/download/update.json.sig", 1<<10, 20*time.Second)
	if err != nil {
		note("update: signature: %v", err)
		return nil, errNoAnswer
	}
	if !signedByUs(b, s) {
		note("update: wrong signature")
		return nil, errUnverified
	}
	var u updateInfo
	if json.Unmarshal(b, &u) != nil || !versionForm.MatchString(u.Version) {
		return nil, errUnverified
	}
	return &u, nil
}

func signedByUs(b, sig []byte) bool {
	d, err := base64.StdEncoding.DecodeString(updatePub)
	if err != nil {
		return false
	}
	k, err := x509.ParsePKIXPublicKey(d)
	pub, ok := k.(*ecdsa.PublicKey)
	if err != nil || !ok {
		return false
	}
	der, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(sig)))
	h := sha256.Sum256(b)
	return err == nil && ecdsa.VerifyASN1(pub, h[:], der)
}

func updateTarget() string { return "exolink-" + runtime.GOOS }

func fetchUpdate(u *updateInfo) ([]byte, error) {
	f, ok := u.Files[updateTarget()]
	if u.Format != 1 || !ok {
		return nil, errors.New("This version cannot be installed from here. Please download it from the release page.")
	}
	if !nameForm.MatchString(f.Name) || f.Size < 1 || f.Size > 200<<20 {
		return nil, errUnverified
	}
	b, err := updateGet("/download/v"+u.Version+"/"+f.Name, f.Size, 10*time.Minute)
	if err != nil {
		note("update: download: %v", err)
		return nil, errNoAnswer
	}
	h := sha256.Sum256(b)
	if int64(len(b)) != f.Size || !strings.EqualFold(hex.EncodeToString(h[:]), f.Sha256) {
		note("update: size or checksum differs")
		return nil, errUnverified
	}
	k, err := hex.DecodeString(updateLock)
	if err != nil || len(k) != 32 || len(b) < len(updateMagic)+12+16 || !bytes.HasPrefix(b, []byte(updateMagic)) {
		return nil, errUnverified
	}
	c, _ := aes.NewCipher(k)
	g, _ := cipher.NewGCM(c)
	b = b[len(updateMagic):]
	app, err := g.Open(nil, b[:12], b[12:], []byte(updateMagic+updateTarget()))
	if err != nil {
		return nil, errUnverified
	}
	return app, nil
}

// replaceProgram puts the new program in the place of path. A running program cannot be overwritten on Windows, but it can be renamed; the old one is deleted at the next
// start. Whatever fails, a working program stays at path
func replaceProgram(path string, app []byte) error {
	fresh, old := path+".new", path+".old"
	fail := errors.New("ExoLink cannot replace its own file here. Please move it to a folder of your own and try again.")
	defer os.Remove(fresh)
	f, err := os.OpenFile(fresh, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0755)
	if err != nil {
		note("update: %T", err)
		return fail
	}
	_, err = f.Write(app)
	err = errors.Join(err, f.Sync(), f.Close(), os.Chmod(fresh, 0755))
	if err != nil {
		return errors.New("The update could not be saved. Is there enough free space?")
	}
	_ = os.Remove(old)
	if err := os.Rename(path, old); err != nil {
		return fail
	}
	if err := os.Rename(fresh, path); err != nil {
		_ = os.Rename(old, path)
		return fail
	}
	return nil
}

func ownPath() (string, error) {
	p, err := os.Executable()
	if err != nil {
		return "", err
	}
	return filepath.EvalSymlinks(p)
}

// cleanUpdate deletes the program of before the last update (it could still be closing at the first try)
func cleanUpdate() {
	if p, err := ownPath(); err == nil {
		for i := 0; i < 5 && exists(p+".old"); i++ {
			if os.Remove(p+".old") == nil {
				return
			}
			time.Sleep(2 * time.Second)
		}
	}
}

// updateAPI: GET: may the button be shown; POST ?do=check: look for a newer version; POST ?do=install: get it, replace this program and start the new one
func updateAPI(r *http.Request, restart func(string)) map[string]any {
	if r.Method != http.MethodPost {
		return map[string]any{"show": updateLock != ""}
	}
	if !updateMu.TryLock() {
		return map[string]any{"ok": false, "text": "Please wait a moment."}
	}
	defer updateMu.Unlock()
	bad := func(err error) map[string]any { return map[string]any{"ok": false, "text": err.Error()} }
	u, err := checkUpdate()
	if err != nil {
		return bad(err)
	}
	if !newer(u.Version, version) {
		return map[string]any{"ok": true, "text": "You have the latest version."}
	}
	if r.URL.Query().Get("do") != "install" {
		return map[string]any{"ok": true, "version": u.Version, "notes": u.Notes}
	}
	app, err := fetchUpdate(u)
	if err != nil {
		return bad(err)
	}
	p, err := ownPath()
	if err == nil {
		err = replaceProgram(p, app)
	}
	if err != nil {
		return bad(err)
	}
	note("update: %s is installed", u.Version)
	time.AfterFunc(700*time.Millisecond, func() { restart(p) }) // (the page gets its answer first)
	return map[string]any{"ok": true, "done": true, "text": "Version " + u.Version + " is installed. ExoLink is restarting."}
}

func restartAs(p string) {
	c := exec.Command(p, os.Args[1:]...)
	if err := c.Start(); err != nil {
		note("update: please start ExoLink again")
		return
	}
	os.Exit(0)
}
