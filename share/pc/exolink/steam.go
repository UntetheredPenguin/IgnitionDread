package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"hash/crc32"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

// "Add to Steam": ExoLink as a non-Steam game, so that it can be started from the library and in the Steam Deck's Gaming Mode. On SteamOS the system's own tool does it (the one behind a
// right-click, "Add to Steam"); elsewhere the entry is written into Steam's list of such games (shortcuts.vdf), which only works while Steam is closed: Steam writes its own copy when it ends.
const steamName = "Orbitals ExoLink"
const steamOSTool = "steamos-add-to-steam"

var errVDF = errors.New("Steam's list of games has an unexpected form. Nothing was changed. In Steam, choose Games, Add a Non-Steam Game instead.")

// steamRoots gives the folders in which Steam may keep its data
var steamRoots = func() []string {
	if runtime.GOOS == "windows" {
		out, _ := exec.Command("reg", "query", `HKCU\Software\Valve\Steam`, "/v", "SteamPath").Output()
		if _, p, ok := strings.Cut(string(out), "REG_SZ"); ok {
			return []string{filepath.FromSlash(strings.TrimSpace(p))}
		}
		return nil
	}
	h, _ := os.UserHomeDir()
	return []string{filepath.Join(h, ".local/share/Steam"), filepath.Join(h, ".steam/steam"), filepath.Join(h, ".var/app/com.valvesoftware.Steam/.local/share/Steam")}
}

// steamConfig is the settings folder of the Steam account used last
func steamConfig(roots []string) string {
	best, at := "", time.Time{}
	for _, r := range roots {
		us, _ := filepath.Glob(filepath.Join(r, "userdata", "*", "config"))
		for _, c := range us {
			if n, err := strconv.ParseUint(filepath.Base(filepath.Dir(c)), 10, 64); err != nil || n == 0 {
				continue
			}
			st, err := os.Stat(filepath.Join(c, "localconfig.vdf"))
			if err != nil {
				st, err = os.Stat(c)
			}
			if err == nil && (best == "" || st.ModTime().After(at)) {
				best, at = c, st.ModTime()
			}
		}
	}
	return best
}

func steamRunning() bool {
	if runtime.GOOS == "windows" {
		out, _ := exec.Command("tasklist", "/FI", "IMAGENAME eq steam.exe", "/NH").Output()
		return bytes.Contains(bytes.ToLower(out), []byte("steam.exe"))
	}
	ps, _ := filepath.Glob("/proc/[0-9]*/comm")
	for _, p := range ps {
		if b, _ := os.ReadFile(p); strings.TrimSpace(string(b)) == "steam" {
			return true
		}
	}
	return false
}

func steamAvailable() bool {
	if runtime.GOOS != "windows" && runtime.GOOS != "linux" {
		return false
	}
	if _, err := exec.LookPath(steamOSTool); err == nil {
		return true
	}
	return steamConfig(steamRoots()) != ""
}

// addToSteam does it and says in one or two sentences what happened
func addToSteam() (string, error) {
	exe, err := os.Executable()
	if err == nil {
		exe, err = filepath.EvalSymlinks(exe)
	}
	if err != nil {
		return "", errors.New("ExoLink could not find its own file")
	}
	const after = " If you move the ExoLink file later, add it again."
	if t, err := exec.LookPath(steamOSTool); err == nil {
		if out, err := exec.Command(t, exe).CombinedOutput(); err != nil {
			note("steam: %v %s", err, out)
			return "", errors.New("Steam did not accept ExoLink. Start Steam, then try again.")
		}
		return "ExoLink has been passed to Steam. You will find it in your library under Non-Steam." + after, nil
	}
	c := steamConfig(steamRoots())
	if c == "" {
		return "", errors.New("Steam was not found. Install it and sign in once.")
	}
	if steamRunning() {
		return "", errors.New("Steam is running. Close it completely (Steam, Exit), then press this again.")
	}
	f := filepath.Join(c, "shortcuts.vdf")
	old, err := os.ReadFile(f)
	if err != nil && !os.IsNotExist(err) {
		return "", errors.New("Steam's list of games could not be read. Nothing was changed.")
	}
	b, there, err := withShortcut(old, exe, steamIcon())
	if err != nil {
		return "", err
	}
	if there {
		return "ExoLink is already in your Steam library.", nil
	}
	if len(old) > 0 {
		if err := os.WriteFile(f+".before-exolink", old, 0o644); err != nil {
			return "", errors.New("No copy of Steam's list could be made, so nothing was changed.")
		}
	}
	if err := os.WriteFile(f+".new", b, 0o644); err == nil {
		err = os.Rename(f+".new", f)
	}
	if now, err := os.ReadFile(f); err != nil || !bytes.Equal(now, b) {
		return "", errors.New("Steam's list of games could not be written. Nothing was changed.")
	}
	return "Done. Start Steam: ExoLink is in your library under Non-Steam." + after, nil
}

// steamIcon keeps the picture in the settings folder and gives its place
func steamIcon() string {
	b, err := uiFS.ReadFile("ui/icon.png")
	if err != nil || writeWhole("icon.png", b) != nil {
		return ""
	}
	return storeFile("icon.png")
}

// ---- shortcuts.vdf: \0 name \0 ... \b is a list, \1 name \0 text \0 a text, \2 name \0 four bytes a number
func vdfList(b []byte, depth int, seen func(path []string, val string), path []string) ([]byte, error) {
	for {
		if len(b) == 0 || depth > 8 {
			return nil, errVDF
		}
		kind := b[0]
		if kind == 8 {
			return b[1:], nil
		}
		name, rest, ok := bytes.Cut(b[1:], []byte{0})
		if !ok {
			return nil, errVDF
		}
		p := append(append([]string{}, path...), strings.ToLower(string(name)))
		switch kind {
		case 0:
			var err error
			if rest, err = vdfList(rest, depth+1, seen, p); err != nil {
				return nil, err
			}
		case 1:
			var v []byte
			if v, rest, ok = bytes.Cut(rest, []byte{0}); !ok {
				return nil, errVDF
			}
			seen(p, string(v))
		case 2:
			if len(rest) < 4 {
				return nil, errVDF
			}
			rest = rest[4:]
		default:
			return nil, errVDF
		}
		b = rest
	}
}

// withShortcut adds ExoLink at the end of the list; everything that is in it stays byte for byte. there: it is in the list already
func withShortcut(old []byte, exe, icon string) (out []byte, there bool, err error) {
	if len(old) == 0 {
		old = []byte("\x00shortcuts\x00\x08\x08")
	}
	quoted, next := `"`+exe+`"`, 0
	rest, err := vdfList(old, 0, func(p []string, v string) {
		if len(p) == 3 && p[2] == "exe" && (v == quoted || v == exe) {
			there = true
		}
		if len(p) == 3 {
			if n, e := strconv.Atoi(p[1]); e == nil && n >= next {
				next = n + 1
			}
		}
	}, nil)
	if err != nil || len(rest) != 0 || !bytes.HasPrefix(bytes.ToLower(old), []byte("\x00shortcuts\x00")) || !bytes.HasSuffix(old, []byte{8, 8}) {
		return nil, false, errVDF
	}
	if there {
		return old, true, nil
	}
	var e []byte
	text := func(k, v string) { e = append(append(append(append(e, 1), k...), 0), append([]byte(v), 0)...) }
	num := func(k string, v uint32) {
		e = binary.LittleEndian.AppendUint32(append(append(append(e, 2), k...), 0), v)
	}
	e = append(append(append(e, 0), strconv.Itoa(next)...), 0)
	num("appid", crc32.ChecksumIEEE([]byte(quoted+steamName))|0x80000000)
	text("AppName", steamName)
	text("Exe", quoted)
	text("StartDir", `"`+filepath.Dir(exe)+`"`)
	text("icon", icon)
	text("ShortcutPath", "")
	text("LaunchOptions", "")
	num("IsHidden", 0)
	num("AllowDesktopConfig", 1)
	num("AllowOverlay", 1)
	num("OpenVR", 0)
	num("Devkit", 0)
	text("DevkitGameID", "")
	num("DevkitOverrideAppID", 0)
	num("LastPlayTime", 0)
	text("FlatpakAppID", "")
	e = append(e, "\x00tags\x00\x08\x08"...)
	n := len(old) - 2
	return append(append(append([]byte{}, old[:n]...), e...), 8, 8), false, nil
}

// inGamingMode: started by Steam in the Steam Deck's full-screen surroundings
func inGamingMode() bool {
	return os.Getenv("GAMESCOPE_WAYLAND_DISPLAY") != "" || strings.EqualFold(os.Getenv("XDG_CURRENT_DESKTOP"), "gamescope")
}
