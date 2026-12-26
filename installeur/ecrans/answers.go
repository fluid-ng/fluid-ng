package main

import (
	"bufio"
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"
)

// The answers file is the installer script's: KEY=value lines, read by the script's own reader. The screens write only what they
// ask (HOSTNAME, DOMAIN, MODULES, SPELL, CONVERT) and leave every other line as it is, as the screens of the script did (tui_setkey).

// Answers is what the screens ask.
type Answers struct {
	Host, Domain string
	Modules      []string // the short names of the modules offered, ticked: front, admin, gateway, eas, spell, convert
}

// modulePrefix is the package prefix of the modules.
const modulePrefix = "fluid-ng-"

// silentModules are installed with the others and never shown: the two-factor module stays off until an administrator sets it up.
var silentModules = []string{"2fa"}

// Packages are the packages the answers name, in the order of the offer, the silent ones with them.
func (a Answers) Packages(offer []string) []string {
	var out []string
	for _, k := range offer {
		if slices.Contains(a.Modules, k) {
			out = append(out, modulePrefix+k)
		}
	}
	if len(out) > 0 {
		for _, k := range silentModules {
			out = append(out, modulePrefix+k)
		}
	}
	return out
}

var keyLine = func(key string) *regexp.Regexp { return regexp.MustCompile(`^[ \t]*` + regexp.QuoteMeta(key) + `=`) }

// setKey sets a key in the content of an answers file, as tui_setkey does: the last active line of the key (the one the reader keeps)
// takes the value, an indented one too; else the value goes under the commented line of the example (#KEY=), else at the end; the
// value "-" removes the active lines. Every other line stays as it is.
func setKey(content []byte, key, val string) []byte {
	var lines []string
	sc := bufio.NewScanner(bytes.NewReader(content))
	sc.Buffer(make([]byte, 1<<20), 1<<20)
	for sc.Scan() {
		lines = append(lines, sc.Text())
	}
	re := keyLine(key)
	last := -1
	for i, l := range lines {
		if re.MatchString(l) {
			last = i
		}
	}
	commented := regexp.MustCompile(`^#` + regexp.QuoteMeta(key) + `=`)
	var out []string
	done := false
	for i, l := range lines {
		if re.MatchString(l) {
			if val == "-" {
				continue
			}
			if i == last {
				out = append(out, key+"="+val)
				done = true
			} else {
				out = append(out, l)
			}
			continue
		}
		out = append(out, l)
		if last < 0 && !done && val != "-" && commented.MatchString(l) {
			out = append(out, key+"="+val)
			done = true
		}
	}
	if last < 0 && !done && val != "-" {
		out = append(out, key+"="+val)
	}
	s := strings.Join(out, "\n")
	if s != "" {
		s += "\n"
	}
	return []byte(s)
}

// getKey reads the last active value of a key, without the comment after it and the quotes, as tui_get does.
func getKey(content []byte, key string) string {
	re := regexp.MustCompile(`^[ \t]*` + regexp.QuoteMeta(key) + `=(.*)$`)
	v := ""
	sc := bufio.NewScanner(bytes.NewReader(content))
	sc.Buffer(make([]byte, 1<<20), 1<<20)
	for sc.Scan() {
		if m := re.FindStringSubmatch(sc.Text()); m != nil {
			v = m[1]
		}
	}
	if i := strings.Index(v, "#"); i >= 0 {
		v = v[:i]
	}
	return strings.TrimSpace(strings.ReplaceAll(v, `"`, ""))
}

// Prefill is what an answers file already says, to start the screens from it.
type Prefill struct {
	Host, Domain string
	Modules      []string // short names of the offered modules the file names
	Extra        []string // the other names of MODULES, kept as they are
	HasModules   bool
	Exists       bool
}

// ReadPrefill reads the answers file at path. A file that is not there is an empty prefill.
func ReadPrefill(path string, offer []string) (Prefill, error) {
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return Prefill{}, nil
	}
	if err != nil {
		return Prefill{}, err
	}
	p := Prefill{Exists: true, Host: getKey(b, "HOSTNAME"), Domain: getKey(b, "DOMAIN")}
	if regexp.MustCompile(`(?m)^MODULES=`).Match(b) {
		p.HasModules = true
		for _, m := range strings.Fields(getKey(b, "MODULES")) {
			short := strings.TrimPrefix(strings.TrimPrefix(m, "zcs-ng-"), modulePrefix)
			switch {
			case short != m && slices.Contains(offer, short):
				p.Modules = append(p.Modules, short)
			case short != m && slices.Contains(silentModules, short):
				// shown nowhere, written again with the others
			default:
				p.Extra = append(p.Extra, m)
			}
		}
	}
	return p, nil
}

// Write puts the answers in the file at path: over the file that is there (every other line kept) or, when fresh, in a new one; the
// file that was there is kept beside it as <file>.before-<date>. The mode is 0600. The write is a rename: the reader sees the old
// file or the new, never half of one.
func Write(path string, a Answers, extra []string, fresh bool, offer []string, now time.Time) error {
	var content []byte
	old, err := os.ReadFile(path)
	exists := err == nil
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if exists && !fresh {
		content = old
	} else {
		content = []byte(fmt.Sprintf("# Written by fluid-ng-installer (the screens) on %s UTC. Every other key keeps its default:\n"+
			"# the whole list, with what each does, is in fluid-ng.conf.example.\n", now.UTC().Format("2006-01-02 15:04:05")))
	}
	set := func(k, v string) { content = setKey(content, k, v) }
	set("HOSTNAME", a.Host)
	set("DOMAIN", a.Domain)
	mods := a.Packages(offer)
	mods = append(mods, extra...)
	if len(mods) == 0 {
		set("MODULES", "-")
	} else {
		set("MODULES", strings.Join(mods, " "))
	}
	// the spell checker and the preview are two answers of their own in the script
	yes := func(k string) string {
		if slices.Contains(a.Modules, k) {
			return "yes"
		}
		return "no"
	}
	if yes("spell") == "no" {
		set("SPELL", "no")
	} else if regexp.MustCompile(`(?m)^[ \t]*#?SPELL=`).Match(content) {
		set("SPELL", "yes")
	}
	if yes("convert") == "no" {
		set("CONVERT", "no")
	} else if regexp.MustCompile(`(?m)^[ \t]*#?CONVERT=`).Match(content) {
		set("CONVERT", "yes")
	}
	if exists {
		if err := copyFile(path, path+".before-"+now.UTC().Format("20060102-150405")); err != nil {
			return err
		}
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), filepath.Base(path)+".new-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		return err
	}
	if _, err := tmp.Write(content); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}

func copyFile(from, to string) error {
	b, err := os.ReadFile(from)
	if err != nil {
		return err
	}
	return os.WriteFile(to, b, 0o600)
}
