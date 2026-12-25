package main

import (
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
)

const (
	nupHeaderSize = 128
	orbitalsTitle = uint64(0x040032B023CA4000)
	nupTOCMinSize = 48
	nupMaxTOCSize = 64 << 20
	nupPkgSize    = 64
	nupDirSize    = 24
	nupFileSize   = 80
)

type NupSummary struct {
	Path         string `json:"path"`
	SizeBytes    int64  `json:"size_bytes"`
	PackageCount uint32 `json:"package_count"`
	TitleID      string `json:"title_id"`
	FileCount    uint32 `json:"file_count"`
	TOCHashHex   string `json:"toc_sha256"`
}

// ValidateNUP verifies that path points to a regular NUP v1 archive with a valid
// header, matching size, SHA-256-verified TOC, and at least one valid package record.
func ValidateNUP(path string) (*NupSummary, error) {
	if path == "" {
		return nil, errors.New("no file chosen")
	}
	st, err := os.Stat(path)
	if err != nil {
		return nil, fmt.Errorf("cannot access .nup file: %w", err)
	}
	if !st.Mode().IsRegular() {
		return nil, errors.New("selected path is not a regular file")
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, fmt.Errorf("cannot open .nup file: %w", err)
	}
	defer f.Close()

	var hdr [nupHeaderSize]byte
	if _, err := io.ReadFull(f, hdr[:]); err != nil {
		return nil, errors.New("the file is too small to be a game file")
	}
	if string(hdr[0:4]) != "NUP\x01" {
		return nil, errors.New("it is not a .nup game file")
	}
	hdrSize := binary.LittleEndian.Uint16(hdr[4:6])
	ver := binary.LittleEndian.Uint16(hdr[6:8])
	tocStart := binary.LittleEndian.Uint64(hdr[8:16])
	tocSize := binary.LittleEndian.Uint64(hdr[16:24])
	var tocHash [32]byte
	copy(tocHash[:], hdr[24:56])
	blobStart := binary.LittleEndian.Uint64(hdr[56:64])
	totalLen := binary.LittleEndian.Uint64(hdr[64:72])
	pkgCount := binary.LittleEndian.Uint32(hdr[72:76])
	flags := binary.LittleEndian.Uint32(hdr[76:80])

	if ver != 1 || flags != 0 {
		return nil, fmt.Errorf("unsupported NUP version (%d) or flags (%d)", ver, flags)
	}
	for _, b := range hdr[96:128] {
		if b != 0 {
			return nil, errors.New("invalid NUP reserved header bytes")
		}
	}
	if hdrSize != nupHeaderSize || tocStart != nupHeaderSize ||
		tocSize < nupTOCMinSize || tocSize > nupMaxTOCSize ||
		tocStart+tocSize > blobStart || blobStart > totalLen ||
		totalLen != uint64(st.Size()) || blobStart%16 != 0 {
		return nil, errors.New("the file is incomplete: its size does not match. Copy it again")
	}

	toc := make([]byte, tocSize)
	if _, err := io.ReadFull(f, toc); err != nil {
		return nil, fmt.Errorf("truncated NUP table of contents: %w", err)
	}
	sum := sha256.Sum256(toc)
	if sum != tocHash {
		return nil, errors.New("the file is damaged: its checksum does not match. Copy it again")
	}
	if string(toc[0:4]) != "TOC\x01" {
		return nil, errors.New("invalid NUP table of contents magic")
	}
	count := binary.LittleEndian.Uint32(toc[4:8])
	ndirs := binary.LittleEndian.Uint64(toc[8:16])
	nfiles := binary.LittleEndian.Uint64(toc[16:24])
	pool := binary.LittleEndian.Uint64(toc[24:32])
	poolSize := binary.LittleEndian.Uint64(toc[32:40])
	if count != pkgCount || pkgCount == 0 || ndirs < uint64(pkgCount) || pool+poolSize > tocSize {
		return nil, errors.New("malformed NUP table of contents counts")
	}

	if uint64(nupTOCMinSize)+uint64(pkgCount)*nupPkgSize > tocSize {
		return nil, errors.New("truncated NUP package table")
	}
	// each package record starts with its title ID; a game, its update and its extras share all but the last 13 bits
	var titleID uint64
	for i := 0; i < int(pkgCount); i++ {
		id := binary.LittleEndian.Uint64(toc[nupTOCMinSize+i*nupPkgSize:])
		if id&^0x1fff == orbitalsTitle&^0x1fff {
			titleID = orbitalsTitle
			break
		}
	}
	if titleID == 0 {
		return nil, errors.New("this is not Orbitals but another game's file")
	}

	return &NupSummary{
		Path:         path,
		SizeBytes:    st.Size(),
		PackageCount: pkgCount,
		TitleID:      fmt.Sprintf("%016X", titleID),
		FileCount:    uint32(nfiles),
		TOCHashHex:   fmt.Sprintf("%x", sum[:8]),
	}, nil
}
