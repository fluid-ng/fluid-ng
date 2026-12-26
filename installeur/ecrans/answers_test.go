package main

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
)

var offer = []string{"front", "admin", "gateway", "eas", "spell", "convert"}

func TestSetKey(t *testing.T) {
	for _, c := range []struct{ name, in, key, val, want string }{
		{"replaced: the last active line", "A=1\nHOSTNAME=old\n# c\nHOSTNAME=older\n", "HOSTNAME", "new", "A=1\nHOSTNAME=old\n# c\nHOSTNAME=new\n"},
		{"indented", "  DOMAIN=x\n", "DOMAIN", "y", "DOMAIN=y\n"},
		{"under the commented example", "# top\n#DOMAIN=example.org\n# next\n", "DOMAIN", "y", "# top\n#DOMAIN=example.org\nDOMAIN=y\n# next\n"},
		{"at the end", "A=1\n", "DOMAIN", "y", "A=1\nDOMAIN=y\n"},
		{"empty file", "", "DOMAIN", "y", "DOMAIN=y\n"},
		{"removed with -", "A=1\nMODULES=a b\nMODULES=c\nB=2\n", "MODULES", "-", "A=1\nB=2\n"},
		{"nothing to remove", "A=1\n", "MODULES", "-", "A=1\n"},
		{"another key with the same start", "HOSTNAME_X=1\n", "HOSTNAME", "h", "HOSTNAME_X=1\nHOSTNAME=h\n"},
	} {
		if got := string(setKey([]byte(c.in), c.key, c.val)); got != c.want {
			t.Errorf("%s:\n got %q\nwant %q", c.name, got, c.want)
		}
	}
}

func TestGetKey(t *testing.T) {
	b := []byte("MODULES=\"fluid-ng-front fluid-ng-admin\" # the modules\nHOSTNAME=a.b.c\nHOSTNAME=mail.example.org  \n")
	if got := getKey(b, "HOSTNAME"); got != "mail.example.org" {
		t.Errorf("HOSTNAME %q", got)
	}
	if got := getKey(b, "MODULES"); got != "fluid-ng-front fluid-ng-admin" {
		t.Errorf("MODULES %q", got)
	}
	if got := getKey(b, "ABSENT"); got != "" {
		t.Errorf("ABSENT %q", got)
	}
}

func TestPackagesAndSilentModule(t *testing.T) {
	a := Answers{Modules: []string{"gateway", "front"}}
	got := a.Packages(offer)
	if want := []string{"fluid-ng-front", "fluid-ng-gateway", "fluid-ng-2fa"}; !slices.Equal(got, want) {
		t.Errorf("%v want %v", got, want)
	}
	if got := (Answers{}).Packages(offer); len(got) != 0 {
		t.Errorf("nothing ticked, nothing installed: %v", got)
	}
}

func TestWriteKeepsTheRest(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "fluid-ng.conf")
	old := "# mine\nARCHIVE=/srv/a.tgz\nMIN_RAM_MB=4096\nHOSTNAME=old.example.org\n#SPELL=yes\nMODULES=fluid-ng-front zcs-ng-other\n"
	if err := os.WriteFile(p, []byte(old), 0o644); err != nil {
		t.Fatal(err)
	}
	now := time.Date(2026, 12, 26, 10, 0, 0, 0, time.UTC)
	a := Answers{Host: "mail.example.org", Domain: "example.org", Modules: []string{"front", "admin", "convert"}}
	if err := Write(p, a, []string{"zcs-ng-other"}, false, offer, now); err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(p)
	s := string(b)
	for _, want := range []string{"# mine\n", "ARCHIVE=/srv/a.tgz\n", "MIN_RAM_MB=4096\n", "HOSTNAME=mail.example.org\n", "DOMAIN=example.org\n",
		"MODULES=fluid-ng-front fluid-ng-admin fluid-ng-convert fluid-ng-2fa zcs-ng-other\n", "SPELL=no\n"} {
		if !strings.Contains(s, want) {
			t.Errorf("%q missing:\n%s", want, s)
		}
	}
	if strings.Contains(s, "CONVERT=") {
		t.Errorf("the preview is on, and the file has no CONVERT line: it stays so:\n%s", s)
	}
	if strings.Contains(s, "old.example.org") {
		t.Error("the old name stayed")
	}
	if fi, err := os.Stat(p); err != nil || fi.Mode().Perm() != 0o600 {
		t.Errorf("mode %v %v", fi, err)
	}
	kept, err := os.ReadFile(p + ".before-20261226-100000")
	if err != nil || string(kept) != old {
		t.Errorf("the old file is not kept as it was: %v %q", err, kept)
	}
}

func TestWriteFresh(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "fluid-ng.conf")
	if err := os.WriteFile(p, []byte("ARCHIVE=/srv/a.tgz\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	a := Answers{Host: "m.example.org", Domain: "example.org", Modules: []string{"front"}}
	if err := Write(p, a, nil, true, offer, time.Now()); err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(p)
	if strings.Contains(string(b), "ARCHIVE=") || !strings.HasPrefix(string(b), "# Written by fluid-ng-installer") {
		t.Errorf("starting again keeps nothing of the old file:\n%s", b)
	}
	if m, _ := filepath.Glob(p + ".before-*"); len(m) != 1 {
		t.Errorf("the old file is kept once: %v", m)
	}
	// no module ticked: MODULES is removed, not left empty
	a.Modules = nil
	if err := Write(p, a, nil, false, offer, time.Now().Add(time.Second)); err != nil {
		t.Fatal(err)
	}
	b, _ = os.ReadFile(p)
	if strings.Contains(string(b), "MODULES=") {
		t.Errorf("MODULES with nothing:\n%s", b)
	}
}

func TestReadPrefill(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "c")
	if pf, err := ReadPrefill(p, offer); err != nil || pf.Exists {
		t.Fatalf("no file: %+v %v", pf, err)
	}
	os.WriteFile(p, []byte("HOSTNAME=m.example.org\nDOMAIN=example.org\nMODULES=fluid-ng-front zcs-ng-gateway fluid-ng-2fa fluid-ng-eas other-pkg\n"), 0o600)
	pf, err := ReadPrefill(p, offer)
	if err != nil || !pf.Exists || !pf.HasModules || pf.Host != "m.example.org" || pf.Domain != "example.org" {
		t.Fatalf("%+v %v", pf, err)
	}
	if want := []string{"front", "gateway", "eas"}; !slices.Equal(pf.Modules, want) {
		t.Errorf("modules %v want %v (the two-factor one is silent)", pf.Modules, want)
	}
	if want := []string{"other-pkg"}; !slices.Equal(pf.Extra, want) {
		t.Errorf("extra %v want %v", pf.Extra, want)
	}
}

func TestParseEventAndTail(t *testing.T) {
	e, err := ParseEvent([]byte(`{"v":1,"t":"2026-12-26T10:00:00Z","ev":"fail","step":"repo","reason":"repo_403","reason_en":"the repository refused","resume":true,"future_field":[1,2]}`))
	if err != nil || e.Reason != "repo_403" || !e.Resume || e.T.Year() != 2026 {
		t.Fatalf("%+v %v", e, err)
	}
	for _, bad := range []string{"", "garbage", `{"v":1}`, `[1]`} {
		if _, err := ParseEvent([]byte(bad)); err == nil {
			t.Errorf("%q accepted", bad)
		}
	}
	p := filepath.Join(t.TempDir(), "ev")
	tail := &Tail{Path: p}
	if evs, err := tail.Read(); err != nil || len(evs) != 0 {
		t.Fatalf("file not there yet: %v %v", evs, err)
	}
	f, _ := os.OpenFile(p, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	f.WriteString(`{"v":1,"ev":"step","step":"check","state":"start"}` + "\n" + `not json` + "\n" + `{"v":1,"ev":"step","step":"che`)
	evs, _ := tail.Read()
	if len(evs) != 1 || tail.Bad != 1 {
		t.Fatalf("a line not ended yet waits: %v bad %d", evs, tail.Bad)
	}
	f.WriteString(`ck","state":"ok"}` + "\n")
	evs, _ = tail.Read()
	if len(evs) != 1 || evs[0].State != "ok" {
		t.Fatalf("the rest of the line: %v", evs)
	}
	if evs, _ = tail.Read(); len(evs) != 0 {
		t.Errorf("nothing new, nothing read: %v", evs)
	}
}

func TestProgress(t *testing.T) {
	var p Progress
	p.Plan([]string{"check", "zimbra", "modules"})
	if p.Current() != 0 {
		t.Errorf("current %d", p.Current())
	}
	p.Apply(Event{Ev: "step", Step: "check", State: "start"})
	p.Apply(Event{Ev: "step", Step: "check", State: "ok"})
	p.Apply(Event{Ev: "step", Step: "zimbra", State: "start", N: 2, Of: 9, LabelEN: "Installing Zimbra"})
	if p.Current() != 1 || p.Steps[1].Of != 9 || p.Steps[1].Label != "Installing Zimbra" {
		t.Errorf("%+v", p)
	}
	p.Apply(Event{Ev: "step", Step: "newstep", State: "start"}) // a step the plan did not name is added
	if len(p.Steps) != 4 {
		t.Errorf("steps %d", len(p.Steps))
	}
	p.Apply(Event{Ev: "fail", Step: "zimbra", Reason: "repo_403"})
	if p.Failed == nil || p.Steps[1].State != "fail" || p.Current() != 1 {
		t.Errorf("%+v", p)
	}
	p.Apply(Event{Ev: "done"})
	if p.Done == nil || p.Failed != nil {
		t.Error("done clears the failure")
	}
}
