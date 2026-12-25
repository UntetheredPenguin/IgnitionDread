package main

import (
	"fmt"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

// Only this program's own page may give it orders: another web site open in the same browser is refused
func ownPage(r *http.Request) bool {
	if h := r.Host; !strings.HasPrefix(h, "127.0.0.1:") {
		return false
	}
	o := r.Header.Get("Origin")
	if o == "" {
		return r.Method == http.MethodGet
	}
	u, err := url.Parse(o)
	return err == nil && u.Host == r.Host
}

// findNups looks for the game file where people usually keep it: beside the builder, Downloads, Desktop, Documents, and one folder below these
func findNups() []string {
	var dirs, out []string
	if exe, err := os.Executable(); err == nil {
		dirs = append(dirs, filepath.Dir(exe), filepath.Dir(filepath.Dir(exe)))
	}
	if h, err := os.UserHomeDir(); err == nil {
		dirs = append(dirs, filepath.Join(h, "Downloads"), filepath.Join(h, "Desktop"), filepath.Join(h, "Documents"))
	}
	seen := map[string]bool{}
	for _, d := range dirs {
		base := strings.Count(filepath.Clean(d), string(filepath.Separator))
		n := 0
		_ = filepath.WalkDir(d, func(p string, e fs.DirEntry, err error) error {
			if n++; n > 5000 {
				return fs.SkipAll
			}
			if err != nil {
				return nil
			}
			if e.IsDir() {
				if strings.Count(filepath.Clean(p), string(filepath.Separator))-base > 1 || (p != d && strings.HasPrefix(e.Name(), ".")) {
					return fs.SkipDir
				}
				return nil
			}
			if strings.EqualFold(filepath.Ext(p), ".nup") && !seen[p] {
				seen[p] = true
				if s, err := ValidateNUP(p); err == nil && s != nil {
					out = append(out, p)
				}
			}
			return nil
		})
	}
	return out
}

// pickFile opens the system's own file window; "" when the player cancels
func pickFile() (string, error) {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "windows":
		ps := `[Console]::OutputEncoding=[Text.Encoding]::UTF8; Add-Type -AssemblyName System.Windows.Forms; $o=New-Object System.Windows.Forms.Form -Property @{TopMost=$true}; ` +
			`$d=New-Object System.Windows.Forms.OpenFileDialog; $d.Title='Choose your Orbitals game file'; $d.Filter='Game file (*.nup)|*.nup'; if($d.ShowDialog($o) -eq 'OK'){$d.FileName}`
		cmd = exec.Command("powershell", "-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-Command", ps)
	case "darwin":
		cmd = exec.Command("osascript", "-e", `POSIX path of (choose file with prompt "Choose your Orbitals game file" of type {"nup"})`)
	default:
		if p, err := exec.LookPath("zenity"); err == nil {
			cmd = exec.Command(p, "--file-selection", "--title=Choose your Orbitals game file", "--file-filter=Game file | *.nup")
		} else if p, err := exec.LookPath("kdialog"); err == nil {
			cmd = exec.Command(p, "--getopenfilename", ".", "*.nup")
		} else {
			return "", fmt.Errorf("no file window available here: type the path instead")
		}
	}
	b, err := cmd.Output()
	if err != nil {
		if _, ok := err.(*exec.ExitError); ok { // cancelled
			return "", nil
		}
		return "", err
	}
	return strings.TrimSpace(string(b)), nil
}

func openFolder(file string) error {
	switch runtime.GOOS {
	case "windows":
		return exec.Command("explorer", "/select,", file).Start()
	case "darwin":
		return exec.Command("open", "-R", file).Start()
	}
	return exec.Command("xdg-open", filepath.Dir(file)).Start()
}
