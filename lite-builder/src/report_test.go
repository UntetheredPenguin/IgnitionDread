package main

import (
	"os"
	"strings"
	"testing"
)

func TestReportMasks(t *testing.T) {
	h, _ := os.UserHomeDir()
	r := problemReport([]string{h + "/Games/x.nup", `C:\Users\Some One\x`, `C:\Users\someone\x`, "/home/someone/x", "from 192.168.1.20", "a.b@example.org"}, "")
	for _, bad := range []string{h, "someone", "192.168", "example.org", "Some One"} {
		if strings.Contains(r, bad) {
			t.Errorf("%q is still in the report:\n%s", bad, r)
		}
	}
	if !strings.Contains(r, "x.nup") {
		t.Error("the file's own name should stay")
	}
}
