package main

import (
	"bytes"
	"crypto/rand"
	"os"
	"testing"
)

func random(n int) []byte { b := make([]byte, n); _, _ = rand.Read(b); return b }

func lock(app []byte, hashes [][]byte) []byte {
	key := random(32)
	out := append([]byte(lockMagic), byte(len(hashes)))
	for _, h := range hashes {
		n := random(12)
		out = append(append(out, n...), lockAEAD(slotKey(h)).Seal(nil, n, key, []byte(lockMagic))...)
	}
	n := random(12)
	return append(append(out, n...), lockAEAD(key).Seal(nil, n, app, []byte(lockMagic))...)
}

func TestLock(t *testing.T) {
	a, b, c := random(32), random(32), random(32)
	app := []byte("the app")
	l := lock(app, [][]byte{a, b})
	for _, h := range [][]byte{a, b} {
		if got, err := unlock(l, [][]byte{c, h}); err != nil || !bytes.Equal(got, app) {
			t.Fatal("the right game file does not open it", err)
		}
	}
	if _, err := unlock(l, [][]byte{c}); err == nil {
		t.Fatal("another file opened it")
	}
	l[len(l)-1] ^= 1
	if _, err := unlock(l, [][]byte{a}); err == nil {
		t.Fatal("a damaged app was accepted")
	}
	for i := 0; i < 80; i++ {
		_, _ = unlock(l[:i], [][]byte{a}) // short files: an error, no crash
	}
}

// For the maker of a release: LOCK_IPA=<app> LOCK_NUP=<game file> LOCK_OUT=<file> go test -run TestMakeLocked
func TestMakeLocked(t *testing.T) {
	ipa, nup, out := os.Getenv("LOCK_IPA"), os.Getenv("LOCK_NUP"), os.Getenv("LOCK_OUT")
	if ipa == "" {
		t.Skip("only for making a release")
	}
	app, err := os.ReadFile(ipa)
	if err != nil {
		t.Fatal(err)
	}
	h, err := memberHashes(nup, lockMember)
	if err != nil {
		t.Fatal(err)
	}
	l := lock(app, h)
	if got, err := unlock(l, h[:1]); err != nil || !bytes.Equal(got, app) {
		t.Fatal("does not open again", err)
	}
	if err := os.WriteFile(out, l, 0644); err != nil {
		t.Fatal(err)
	}
	t.Logf("%d game program version(s), %d bytes", len(h), len(l))
}
