package main

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func names(t *testing.T, b []byte) (out []string) {
	rest, err := vdfList(b, 0, func(p []string, v string) {
		if len(p) == 3 && p[2] == "appname" {
			out = append(out, p[1]+":"+v)
		}
	}, nil)
	if err != nil || len(rest) != 0 {
		t.Fatal(err, rest)
	}
	return
}

func TestShortcuts(t *testing.T) {
	one, there, err := withShortcut(nil, "/home/deck/Apps/OrbitalsExoLink", "/x/icon.png")
	if err != nil || there || len(names(t, one)) != 1 {
		t.Fatal(err, there)
	}
	again, there, err := withShortcut(one, "/home/deck/Apps/OrbitalsExoLink", "")
	if err != nil || !there || !bytes.Equal(again, one) {
		t.Fatal("added twice")
	}
	two, there, err := withShortcut(one, `C:\Games\OrbitalsExoLink.exe`, "")
	if n := names(t, two); err != nil || there || len(n) != 2 || n[1] != "1:"+steamName || !bytes.HasPrefix(two, one[:len(one)-2]) {
		t.Fatal(err, n)
	}
	// an older, shorter entry of another game with a gap in the numbers and other capitals
	other := []byte("\x00shortcuts\x00\x004\x00\x01appname\x00Another Game\x00\x01exe\x00\"/usr/bin/x\"\x00\x02LastPlayTime\x00\x08\x08\x08\x08\x00tags\x00\x010\x00favorite\x00\x08\x08\x08\x08")
	three, _, err := withShortcut(other, "/a/b", "")
	if n := names(t, three); err != nil || len(n) != 2 || n[0] != "4:Another Game" || n[1] != "5:"+steamName || !bytes.HasPrefix(three, other[:len(other)-2]) {
		t.Fatal(err, n)
	}
	for i := 1; i < len(two); i++ { // a cut-off file is never written back
		if _, _, err := withShortcut(two[:i], "/new/path", ""); err == nil {
			t.Fatal("accepted a file cut at", i)
		}
	}
	for _, bad := range []string{"hello", "\x00other\x00\x08\x08", "\x00shortcuts\x00\x08\x08\x08", "\x00shortcuts\x00\x07x\x00\x08\x08"} {
		if _, _, err := withShortcut([]byte(bad), "/a", ""); err == nil {
			t.Fatalf("accepted %q", bad)
		}
	}
}

func TestSteamConfig(t *testing.T) {
	r := t.TempDir()
	for i, u := range []string{"0", "111", "222", "anonymous"} {
		c := filepath.Join(r, "userdata", u, "config")
		_ = os.MkdirAll(c, 0o755)
		f := filepath.Join(c, "localconfig.vdf")
		_ = os.WriteFile(f, nil, 0o644)
		_ = os.Chtimes(f, time.Now(), time.Now().Add(time.Duration(-i)*time.Hour))
	}
	if c := steamConfig([]string{"/nowhere", r}); filepath.Base(filepath.Dir(c)) != "111" {
		t.Fatal(c)
	}
}

// the whole way on a pretended Steam folder: first entry, copy of the old list, pressed twice, damaged list left alone
func TestAddToSteam(t *testing.T) {
	r := t.TempDir()
	t.Setenv("HOME", r)
	t.Setenv("XDG_CONFIG_HOME", filepath.Join(r, "cfg"))
	t.Setenv("PATH", r)
	old := steamRoots
	steamRoots = func() []string { return []string{r} }
	defer func() { steamRoots = old }()
	if _, err := addToSteam(); err == nil {
		t.Fatal("no Steam, but no error")
	}
	c := filepath.Join(r, "userdata", "12345", "config")
	if err := os.MkdirAll(c, 0o755); err != nil {
		t.Fatal(err)
	}
	f := filepath.Join(c, "shortcuts.vdf")
	before, _, _ := withShortcut(nil, "/another/game", "")
	_ = os.WriteFile(f, before, 0o644)
	if s, err := addToSteam(); err != nil {
		t.Fatal(s, err)
	}
	now, _ := os.ReadFile(f)
	kept, _ := os.ReadFile(f + ".before-exolink")
	if len(names(t, now)) != 2 || !bytes.Equal(kept, before) {
		t.Fatal("wrong list or no copy")
	}
	if _, err := addToSteam(); err != nil {
		t.Fatal(err)
	}
	if b, _ := os.ReadFile(f); !bytes.Equal(b, now) {
		t.Fatal("changed by the second press")
	}
	_ = os.WriteFile(f, now[:40], 0o644)
	if _, err := addToSteam(); err == nil {
		t.Fatal("a damaged list was accepted")
	}
	if b, _ := os.ReadFile(f); !bytes.Equal(b, now[:40]) {
		t.Fatal("a damaged list was changed")
	}
}
