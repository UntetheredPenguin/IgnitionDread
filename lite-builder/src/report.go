package main

import (
	"os"
	"os/user"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
)

var (
	reUserDir = regexp.MustCompile(`(?i)([A-Z]:\\Users\\|/home/|/Users/)[^\\/\n"']+`)
	reIP      = regexp.MustCompile(`\b\d{1,3}(\.\d{1,3}){3}\b`)
	reMail    = regexp.MustCompile(`[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}`)
)

// maskText takes the home folder, the account and computer names, addresses and e-mail addresses out of a text
func maskText(s string) string {
	if h, err := os.UserHomeDir(); err == nil && len(h) > 3 {
		s = strings.ReplaceAll(s, h, "~")
	}
	s = reUserDir.ReplaceAllString(s, "${1}[user]")
	s = reMail.ReplaceAllString(s, "[email]")
	s = reIP.ReplaceAllString(s, "[ip]")
	names := map[string]string{}
	if u, err := user.Current(); err == nil {
		names[filepath.Base(strings.ReplaceAll(u.Username, `\`, "/"))] = "[user]"
		names[u.Name] = "[name]"
	}
	if h, err := os.Hostname(); err == nil {
		names[h] = "[computer]"
	}
	for n, to := range names {
		if len(n) >= 3 {
			s = regexp.MustCompile(`(?i)\b`+regexp.QuoteMeta(n)+`\b`).ReplaceAllString(s, to)
		}
	}
	return s
}

// problemReport is the text behind "Copy a problem report": program, system, tools, what the last build said
func problemReport(logs []string, buildErr string) string {
	var b strings.Builder
	b.WriteString("PROBLEM REPORT (ExoLink Builder)\n\nWhat happened: (please describe it here)\n\n")
	b.WriteString("Program: v" + version + ", " + runtime.GOOS + "/" + runtime.GOARCH + "\n")
	if buildErr != "" {
		b.WriteString("Error: " + buildErr + "\n")
	}
	b.WriteString("\nLast build:\n")
	if len(logs) == 0 {
		b.WriteString("(none yet)\n")
	}
	b.WriteString(strings.Join(logs, "\n") + "\n")
	return maskText(b.String())
}
