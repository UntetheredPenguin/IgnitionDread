package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

// The ready-made apps (share/prebuilt/*.locked: Android, iPhone, Windows, Linux) are encrypted. The key comes from the player's own game file: the checksum of one of
// its small program files. The key is not in this source and not in the download.
// File: "EXOL1\n", number of slots (1 byte), per slot nonce (12) + the content key, encrypted for one version of the game (32 + 16), then nonce (12) + the app.
const (
	lockMagic  = "EXOL1\n"
	lockMember = "subsdk0"
	slotSize   = 12 + 32 + 16
)

// memberHashes returns the checksums which the game file's own list gives for every program file of that name (the game and its update can differ).
func memberHashes(path, member string) ([][]byte, error) {
	if _, err := ValidateNUP(path); err != nil {
		return nil, err
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	hdr := make([]byte, nupHeaderSize)
	if _, err := f.ReadAt(hdr, 0); err != nil {
		return nil, err
	}
	toc := make([]byte, binary.LittleEndian.Uint64(hdr[16:24]))
	if _, err := f.ReadAt(toc, nupHeaderSize); err != nil {
		return nil, err
	}
	le := binary.LittleEndian
	size := uint64(len(toc))
	pkgs, dirs, files := uint64(le.Uint32(toc[4:8])), le.Uint64(toc[8:16]), le.Uint64(toc[16:24])
	pool, poolSize := le.Uint64(toc[24:32]), le.Uint64(toc[32:40])
	if dirs > size/nupDirSize || files > size/nupFileSize || pool > size || poolSize > size-pool {
		return nil, errors.New("the game file is damaged")
	}
	at := nupTOCMinSize + pkgs*nupPkgSize + dirs*nupDirSize
	if at+files*nupFileSize > size {
		return nil, errors.New("the game file is damaged")
	}
	var out [][]byte
	for i := uint64(0); i < files; i++ {
		r := toc[at+i*nupFileSize:]
		off, n := uint64(le.Uint32(r)), uint64(le.Uint32(r[4:]))
		if off+n > poolSize || string(toc[pool+off:pool+off+n]) != member {
			continue
		}
		h := append([]byte(nil), r[32:64]...)
		known := false
		for _, o := range out {
			known = known || bytes.Equal(o, h)
		}
		if !known {
			out = append(out, h)
		}
	}
	if len(out) == 0 {
		return nil, errors.New("this file does not contain the game's program files")
	}
	return out, nil
}

func lockAEAD(key []byte) cipher.AEAD {
	b, _ := aes.NewCipher(key) // (always 32 bytes)
	g, _ := cipher.NewGCM(b)
	return g
}

func slotKey(h []byte) []byte {
	m := hmac.New(sha256.New, []byte("Orbitals ExoLink, ready-made app, version 1"))
	m.Write(h)
	return m.Sum(nil)
}

func unlock(blob []byte, hashes [][]byte) ([]byte, error) {
	if len(blob) < len(lockMagic)+1 || string(blob[:len(lockMagic)]) != lockMagic {
		return nil, errors.New("the prepared app is damaged; please unpack the complete ZIP again")
	}
	n := int(blob[len(lockMagic)])
	slots := blob[len(lockMagic)+1:]
	if len(slots) < n*slotSize+12 {
		return nil, errors.New("the prepared app is damaged; please unpack the complete ZIP again")
	}
	body := slots[n*slotSize:]
	for i := 0; i < n; i++ {
		s := slots[i*slotSize : (i+1)*slotSize]
		for _, h := range hashes {
			key, err := lockAEAD(slotKey(h)).Open(nil, s[:12], s[12:], []byte(lockMagic))
			if err != nil {
				continue
			}
			app, err := lockAEAD(key).Open(nil, body[:12], body[12:], []byte(lockMagic))
			if err != nil {
				return nil, errors.New("the prepared app is damaged; please unpack the complete ZIP again")
			}
			return app, nil
		}
	}
	return nil, errors.New("this is Orbitals, but a version that this builder does not recognise yet. Please report it on the project page together with your game's version number")
}

// The ready-made apps: the locked file in share/prebuilt, the name of the finished file, may it be started
var readyApps = map[string]struct {
	locked, name string
	mode         os.FileMode
}{
	"android": {"ExoLink-Android.locked", "OrbitalsExoLink.apk", 0644}, // signed with the project's key: later versions install over it
	"ios":     {"ExoLink-iPhone.locked", "OrbitalsExoLink.ipa", 0644},  // unsigned: Apple wants each player to sign it with their own Apple ID (Sideloadly does that)
	"windows": {"ExoLink-Windows.locked", "OrbitalsExoLink.exe", 0755},
	"linux":   {"ExoLink-Linux.locked", "OrbitalsExoLink", 0755},
}

func UnlockReady(target, nupPath, outDir string, logFn func(string)) (string, error) {
	r := readyApps[target]
	h, err := memberHashes(nupPath, lockMember)
	if err != nil {
		return "", fmt.Errorf("please choose your own game file first: %w", err)
	}
	share := findShareDir()
	blob, err := os.ReadFile(filepath.Join(share, "prebuilt", r.locked))
	if err != nil {
		return "", errors.New("the prepared app is missing; please unpack the complete ZIP and start the builder from that folder")
	}
	logFn("Building the app with your game file...")
	app, err := unlock(blob, h)
	if err != nil {
		return "", err
	}
	if outDir == "" {
		outDir = filepath.Join(filepath.Dir(share), "out")
	}
	if err := os.MkdirAll(outDir, 0755); err != nil {
		return "", err
	}
	dst := filepath.Join(outDir, r.name)
	if err := os.WriteFile(dst, app, r.mode); err != nil {
		return "", fmt.Errorf("the file could not be written (is ExoLink still open?): %w", err)
	}
	logFn("Ready: " + dst)
	return dst, os.Chmod(dst, r.mode)
}
