package main

// Signs a ready-made, aligned APK with the player's own key (APK Signature Scheme v2, RSA-2048 with SHA-256), so that no Java, Android SDK or NDK is needed.
// https://source.android.com/docs/security/features/apksigning/v2 . The key is made on first use and kept in the player's own settings folder: a later
// build with the same key updates the app on the phone instead of being refused.

import (
	"bytes"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"encoding/pem"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"time"
)

const (
	v2BlockID   = 0x7109871a
	rsaPkcs1256 = 0x0103
	apkMagic    = "APK Sig Block 42"
)

func u32(n int) []byte { b := make([]byte, 4); binary.LittleEndian.PutUint32(b, uint32(n)); return b }
func u64(n int) []byte { b := make([]byte, 8); binary.LittleEndian.PutUint64(b, uint64(n)); return b }

// lp = the parts one after another, with their total length in front
func lp(parts ...[]byte) []byte { b := bytes.Join(parts, nil); return append(u32(len(b)), b...) }

func signingKey() (*rsa.PrivateKey, []byte, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		return nil, nil, err
	}
	dir = filepath.Join(dir, "IgnitionDread")
	path := filepath.Join(dir, "lite-app-key.pem")
	if raw, err := os.ReadFile(path); err == nil {
		kb, rest := pem.Decode(raw)
		cb, _ := pem.Decode(rest)
		if kb != nil && cb != nil {
			if k, err := x509.ParsePKCS1PrivateKey(kb.Bytes); err == nil {
				return k, cb.Bytes, nil
			}
		}
		return nil, nil, fmt.Errorf("the signing key %s is damaged: move it away and try again (the app must then be removed from the phone once)", path)
	}
	k, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		return nil, nil, err
	}
	serial, err := rand.Int(rand.Reader, big.NewInt(1<<62))
	if err != nil {
		return nil, nil, err
	}
	t := &x509.Certificate{SerialNumber: serial, Subject: pkix.Name{CommonName: "Orbitals ExoLink"},
		NotBefore: time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC), NotAfter: time.Date(2056, 1, 1, 0, 0, 0, 0, time.UTC)}
	cert, err := x509.CreateCertificate(rand.Reader, t, t, &k.PublicKey, k)
	if err != nil {
		return nil, nil, err
	}
	out := append(pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(k)}), pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: cert})...)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, nil, err
	}
	return k, cert, os.WriteFile(path, out, 0600)
}

func signAPK(apk []byte, k *rsa.PrivateKey, cert []byte) ([]byte, error) {
	eocd := bytes.LastIndex(apk, []byte("PK\x05\x06"))
	if eocd < 0 || eocd+22 > len(apk) {
		return nil, fmt.Errorf("the app file is damaged (no ZIP end record)")
	}
	cd := int(binary.LittleEndian.Uint32(apk[eocd+16:]))
	if cd <= 0 || cd+int(binary.LittleEndian.Uint32(apk[eocd+12:])) != eocd {
		return nil, fmt.Errorf("the app file is damaged (ZIP directory)")
	}
	if cd >= 16 && string(apk[cd-16:cd]) == apkMagic {
		return nil, fmt.Errorf("the app file is signed already")
	}
	// the digest treats the end record as if the directory began where the signing block begins: that is the unsigned file's own value
	var digests []byte
	count := 0
	for _, sec := range [][]byte{apk[:cd], apk[cd:eocd], apk[eocd:]} {
		for len(sec) > 0 {
			n := min(len(sec), 1<<20)
			h := sha256.New()
			h.Write([]byte{0xa5})
			h.Write(u32(n))
			h.Write(sec[:n])
			digests = h.Sum(digests)
			sec = sec[n:]
			count++
		}
	}
	top := sha256.New()
	top.Write([]byte{0x5a})
	top.Write(u32(count))
	top.Write(digests)
	signed := bytes.Join([][]byte{lp(lp(u32(rsaPkcs1256), lp(top.Sum(nil)))), lp(lp(cert)), lp()}, nil)
	sum := sha256.Sum256(signed)
	sig, err := rsa.SignPKCS1v15(rand.Reader, k, crypto.SHA256, sum[:])
	if err != nil {
		return nil, err
	}
	pub, err := x509.MarshalPKIXPublicKey(&k.PublicKey)
	if err != nil {
		return nil, err
	}
	value := lp(lp(lp(signed), lp(lp(u32(rsaPkcs1256), lp(sig))), lp(pub)))
	pair := bytes.Join([][]byte{u64(4 + len(value)), u32(v2BlockID), value}, nil)
	size := len(pair) + 8 + 16
	block := bytes.Join([][]byte{u64(size), pair, u64(size), []byte(apkMagic)}, nil)
	end := bytes.Clone(apk[eocd:])
	binary.LittleEndian.PutUint32(end[16:], uint32(cd+len(block)))
	return bytes.Join([][]byte{apk[:cd], block, apk[cd:eocd], end}, nil), nil
}

// The ready-made app beside the builder (share/prebuilt), signed for this player. Same source as share/android; "build from source" makes it anew
func prebuiltAPK(share string) string {
	return filepath.Join(share, "prebuilt", "OrbitalsShare-unsigned.apk")
}

func SignPrebuiltLite(nupPath, outDir string, logFn func(string)) (string, error) {
	if _, err := ValidateNUP(nupPath); err != nil {
		return "", fmt.Errorf("please choose your own game file first: %w", err)
	}
	share := findShareDir()
	raw, err := os.ReadFile(prebuiltAPK(share))
	if err != nil {
		return "", fmt.Errorf("the ready-made app is missing: unpack the whole ZIP and start the builder from that folder")
	}
	logFn("Making the app yours: signing it with your own key...")
	k, cert, err := signingKey()
	if err != nil {
		return "", err
	}
	out, err := signAPK(raw, k, cert)
	if err != nil {
		return "", err
	}
	if outDir == "" {
		outDir = filepath.Join(filepath.Dir(share), "out")
	}
	if err := os.MkdirAll(outDir, 0755); err != nil {
		return "", err
	}
	dst := filepath.Join(outDir, "OrbitalsExoLink.apk")
	if err := os.WriteFile(dst, out, 0644); err != nil {
		return "", err
	}
	logFn("Ready: " + dst)
	return dst, nil
}
