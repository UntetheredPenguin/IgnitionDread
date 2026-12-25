package main

import (
	"crypto/sha256"
	"encoding/binary"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// a tiny made-up archive with one package of the given title
func fake(t *testing.T, title uint64) string {
	toc := make([]byte, nupTOCMinSize+nupPkgSize)
	copy(toc, "TOC\x01")
	binary.LittleEndian.PutUint32(toc[4:], 1)
	binary.LittleEndian.PutUint64(toc[8:], 1)
	binary.LittleEndian.PutUint64(toc[nupTOCMinSize:], title)
	h := make([]byte, nupHeaderSize)
	copy(h, "NUP\x01")
	binary.LittleEndian.PutUint16(h[4:], nupHeaderSize)
	binary.LittleEndian.PutUint16(h[6:], 1)
	binary.LittleEndian.PutUint64(h[8:], nupHeaderSize)
	binary.LittleEndian.PutUint64(h[16:], uint64(len(toc)))
	sum := sha256.Sum256(toc)
	copy(h[24:], sum[:])
	all := append(h, toc...)
	for len(all)%16 != 0 {
		all = append(all, 0)
	}
	binary.LittleEndian.PutUint64(all[56:], uint64(len(all)))
	binary.LittleEndian.PutUint64(all[64:], uint64(len(all)))
	binary.LittleEndian.PutUint32(all[72:], 1)
	p := filepath.Join(t.TempDir(), "x.nup")
	if err := os.WriteFile(p, all, 0600); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestOnlyOrbitals(t *testing.T) {
	for _, id := range []uint64{orbitalsTitle, orbitalsTitle | 0x800, orbitalsTitle | 0x1001} {
		if _, err := ValidateNUP(fake(t, id)); err != nil {
			t.Errorf("%016X refused: %v", id, err)
		}
	}
	for _, id := range []uint64{0, 0x01007EF00011E000, 0x040032B023CA6000} {
		if _, err := ValidateNUP(fake(t, id)); err == nil || !strings.Contains(err.Error(), "another game") {
			t.Errorf("%016X not refused as another game: %v", id, err)
		}
	}
}

func TestSignedOnce(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	t.Setenv("AppData", t.TempDir())
	raw, err := os.ReadFile("../../share/prebuilt/OrbitalsShare-unsigned.apk")
	if err != nil {
		t.Skip("no ready-made app here")
	}
	k, c, err := signingKey()
	if err != nil {
		t.Fatal(err)
	}
	k2, _, err := signingKey()
	if err != nil || !k.Equal(k2) {
		t.Fatal("the key was not kept")
	}
	out, err := signAPK(raw, k, c)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := signAPK(out, k, c); err == nil {
		t.Error("signed twice")
	}
}
