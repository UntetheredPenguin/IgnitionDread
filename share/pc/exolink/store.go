package main

import (
	"crypto/ecdh"
	"encoding/json"
	"os"
	"path/filepath"
	"sync"
)

// The player's settings and friends, and the key behind their friend code, in the user's own settings folder. (The page's own storage would not last: its address changes
// with every start.)
var storeMu sync.Mutex

func storeFile(name string) string {
	d, err := os.UserConfigDir()
	if err != nil {
		return ""
	}
	d = filepath.Join(d, "Orbitals ExoLink")
	_ = os.MkdirAll(d, 0o700)
	return filepath.Join(d, name)
}
func writeWhole(name string, b []byte) error { // never half a file
	f := storeFile(name)
	if err := os.WriteFile(f+".new", b, 0o600); err != nil {
		return err
	}
	return os.Rename(f+".new", f)
}

// loadStore gives the settings as JSON that can stand in the page's script
func loadStore() []byte {
	storeMu.Lock()
	defer storeMu.Unlock()
	b, _ := os.ReadFile(storeFile("settings.json"))
	var o map[string]any
	if json.Unmarshal(b, &o) != nil || o == nil {
		return []byte("{}")
	}
	b, _ = json.Marshal(o) // (< and > are escaped)
	return b
}
func saveStore(b []byte) {
	storeMu.Lock()
	defer storeMu.Unlock()
	var o map[string]any
	if json.Unmarshal(b, &o) == nil && o != nil {
		if err := writeWhole("settings.json", b); err != nil {
			note("the settings could not be saved: %v", err)
		}
	}
}

// myKey is this computer's lasting key for friends (32 random bytes, made at the first use)
func myKey() []byte {
	storeMu.Lock()
	defer storeMu.Unlock()
	b, err := os.ReadFile(storeFile("online-identity.key"))
	if err == nil && len(b) == 32 {
		return b
	}
	b = random(32)
	if err := writeWhole("online-identity.key", b); err != nil {
		note("the key for your friend code could not be saved: %v", err)
	}
	return b
}
func myCode() string {
	k, err := ecdh.X25519().NewPrivateKey(myKey())
	if err != nil {
		return ""
	}
	return friendCode(friendPrint(k.PublicKey().Bytes()))
}
