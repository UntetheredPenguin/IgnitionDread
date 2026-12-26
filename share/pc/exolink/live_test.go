package main

import (
	"os"
	"testing"
)

func TestLive(t *testing.T) {
	if os.Getenv("LIVE") == "" {
		t.Skip("only by hand: asks GitHub")
	}
	updateLock = os.Getenv("LIVE")
	u, err := checkUpdate()
	if err != nil {
		t.Fatal(err)
	}
	t.Log("newest", u.Version, "| for 0.0.23 newer:", newer(u.Version, "0.0.23"), "| for 0.0.22 newer:", newer(u.Version, "0.0.22"), "|", u.Notes)
	for _, x := range []string{"exolink-windows", "exolink-linux", "exolink-android"} {
		f := u.Files[x]
		b, err := updateGet("/download/v"+u.Version+"/"+f.Name, f.Size, 120e9)
		t.Log(x, len(b) == int(f.Size), err)
	}
}
