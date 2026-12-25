package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNewer(t *testing.T) {
	for _, c := range []struct {
		a, b string
		want bool
	}{{"0.0.24", "0.0.23", true}, {"0.0.23", "0.0.23", false}, {"0.0.9", "0.0.23", false}, {"0.1", "0.0.99", true}, {"0.0.23.1", "0.0.23", true}, {"0.0.23", "0.0.23.0", false}} {
		if newer(c.a, c.b) != c.want {
			t.Error(c)
		}
	}
}

func TestUpdate(t *testing.T) {
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	other, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	d, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	oldBase, oldPub, oldLock, oldVer := updateBase, updatePub, updateLock, version
	defer func() { updateBase, updatePub, updateLock, version = oldBase, oldPub, oldLock, oldVer }()
	lockKey := sha256.Sum256([]byte("test"))
	updatePub, updateLock, version = base64.StdEncoding.EncodeToString(d), hex.EncodeToString(lockKey[:]), "0.0.23"
	seal := func(target string) []byte {
		c, _ := aes.NewCipher(lockKey[:])
		g, _ := cipher.NewGCM(c)
		n := make([]byte, 12)
		return append([]byte(updateMagic), g.Seal(n, n, []byte("the new program"), []byte(updateMagic+target))...)
	}
	good := seal(updateTarget())
	type fault struct {
		name, want string
		change     func(u *updateInfo, body *[]byte, signer **ecdsa.PrivateKey, raw *[]byte)
	}
	for _, f := range []fault{
		{"all right", "", nil},
		{"signed by someone else", errUnverified.Error(), func(_ *updateInfo, _ *[]byte, s **ecdsa.PrivateKey, _ *[]byte) { *s = other }},
		{"text changed after signing", errUnverified.Error(), func(_ *updateInfo, _ *[]byte, _ **ecdsa.PrivateKey, r *[]byte) { *r = []byte(" ") }},
		{"file changed", errUnverified.Error(), func(_ *updateInfo, b *[]byte, _ **ecdsa.PrivateKey, _ *[]byte) { (*b)[30] ^= 1 }},
		{"file cut off", errUnverified.Error(), func(_ *updateInfo, b *[]byte, _ **ecdsa.PrivateKey, _ *[]byte) { *b = (*b)[:20] }},
		{"file of another app", errUnverified.Error(), func(u *updateInfo, b *[]byte, _ **ecdsa.PrivateKey, _ *[]byte) {
			*b = seal("exolink-other")
			h := sha256.Sum256(*b)
			u.Files[updateTarget()] = updateFile{"a.bin", int64(len(*b)), hex.EncodeToString(h[:])}
		}},
		{"name with a path", errUnverified.Error(), func(u *updateInfo, _ *[]byte, _ **ecdsa.PrivateKey, _ *[]byte) {
			x := u.Files[updateTarget()]
			x.Name = "../../x"
			u.Files[updateTarget()] = x
		}},
		{"version with a path", errUnverified.Error(), func(u *updateInfo, _ *[]byte, _ **ecdsa.PrivateKey, _ *[]byte) { u.Version = "9/../1" }},
		{"same version", "latest", func(u *updateInfo, _ *[]byte, _ **ecdsa.PrivateKey, _ *[]byte) { u.Version = "0.0.23" }},
		{"unknown format", "release page", func(u *updateInfo, _ *[]byte, _ **ecdsa.PrivateKey, _ *[]byte) { u.Format = 2 }},
		{"no file for this system", "release page", func(u *updateInfo, _ *[]byte, _ **ecdsa.PrivateKey, _ *[]byte) { u.Files = nil }},
	} {
		body, signer := append([]byte(nil), good...), k
		h := sha256.Sum256(good)
		u := &updateInfo{1, "0.0.24", "n", map[string]updateFile{updateTarget(): {"a.bin", int64(len(good)), hex.EncodeToString(h[:])}}}
		var extra []byte
		if f.change != nil {
			f.change(u, &body, &signer, &extra)
		}
		j, _ := json.Marshal(u)
		jh := sha256.Sum256(j)
		sig, _ := ecdsa.SignASN1(rand.Reader, signer, jh[:])
		j = append(j, extra...)
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			switch r.URL.Path {
			case "/latest/download/update.json":
				_, _ = w.Write(j)
			case "/latest/download/update.json.sig":
				_, _ = w.Write([]byte(base64.StdEncoding.EncodeToString(sig) + "\n"))
			case "/download/v0.0.24/a.bin":
				_, _ = w.Write(body)
			default:
				http.NotFound(w, r)
			}
		}))
		updateBase = srv.URL
		got := ""
		if x, err := checkUpdate(); err != nil {
			got = err.Error()
		} else if !newer(x.Version, version) {
			got = "latest"
		} else if app, err := fetchUpdate(x); err != nil {
			got = err.Error()
		} else if string(app) != "the new program" {
			got = "wrong content"
		}
		srv.Close()
		if got != f.want && (f.want == "" || !strings.Contains(got, f.want)) {
			t.Errorf("%s: %q, expected %q", f.name, got, f.want)
		}
	}
	if _, err := checkUpdate(); err != errNoAnswer { // (the server is gone)
		t.Error("no server:", err)
	}
}

func TestReplaceProgram(t *testing.T) {
	d := t.TempDir()
	p := filepath.Join(d, "Exo Link")
	_ = os.WriteFile(p, []byte("old"), 0755)
	_ = os.WriteFile(p+".old", []byte("older"), 0755)
	if err := replaceProgram(p, []byte("new")); err != nil {
		t.Fatal(err)
	}
	a, _ := os.ReadFile(p)
	b, _ := os.ReadFile(p + ".old")
	st, _ := os.Stat(p)
	if string(a) != "new" || string(b) != "old" || st.Mode()&0111 == 0 || exists(p+".new") {
		t.Fatal(string(a), string(b), st.Mode())
	}
	_ = os.Chmod(d, 0555)
	defer os.Chmod(d, 0755)
	if replaceProgram(p, []byte("x")) == nil {
		t.Error("a folder without write permission must be refused")
	}
	if a, _ = os.ReadFile(p); string(a) != "new" {
		t.Error("the working program was lost")
	}
}
