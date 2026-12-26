// fluid-ng-installer-screens: the screens of the Fluid-NG installer. It asks the questions (name, domain, modules), shows what the
// installation will do, then follows the installation through the events the installer writes (docs/installeur.md, "Events"). It
// changes nothing itself: the installer script does every gesture, and the answers file stays the reference.
//
//	fluid-ng-installer-screens [--lang fr|en] [--theme dark|light] [--ascii] [--installer <path>] [--answers <file>]
//	fluid-ng-installer-screens --selftest
//
// An installation runs in a driver (the hidden command "drive") started apart from the terminal, so that a closed window or a dropped
// connection does not stop it; the screens that start again follow it.
package main

import (
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"

	tea "charm.land/bubbletea/v2"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "drive" {
		os.Exit(driveMain(os.Args[2:]))
	}
	lang := flag.String("lang", "", "fr or en (default: from LANG)")
	themeF := flag.String("theme", "", "dark or light (default: the terminal's)")
	ascii := flag.Bool("ascii", false, "the plain fallback: no colour, no symbol outside ASCII")
	inst := flag.String("installer", "", "the installer's path (default: fluid-ng-installer beside this program)")
	ans := flag.String("answers", "/root/fluid-ng.conf", "the answers file")
	state := flag.String("state", "/root/fluid-ng-installer", "the installer's state directory (only root writes there)")
	zdir := flag.String("zimbra", "/opt/zimbra", "where Zimbra is installed")
	anyUser := flag.Bool("any-user", false, "for tests: do not ask for root")
	selftest := flag.Bool("selftest", false, "exit 0 when the screens can start here")
	flag.Parse()

	loc := os.Getenv("LC_ALL")
	if loc == "" {
		loc = os.Getenv("LANG")
	}
	l := *lang
	if l == "" {
		l = "en"
		if strings.HasPrefix(loc, "fr") {
			l = "fr"
		}
	}
	term := os.Getenv("TERM")
	if *selftest {
		if term == "" || term == "dumb" || term == "unknown" {
			os.Exit(3)
		}
		os.Exit(0)
	}
	limited := term == "" || term == "dumb" || term == "vt100" || term == "ansi" || term == "linux"
	utf8 := strings.Contains(strings.ToLower(loc), "utf-8") || strings.Contains(strings.ToLower(loc), "utf8")
	lk := look{color: !*ascii && os.Getenv("NO_COLOR") == "" && term != "" && term != "dumb" && term != "vt100" && term != "ansi",
		uni: !*ascii && utf8 && !limited, dark: *themeF != "light"}

	if !*anyUser && os.Geteuid() != 0 {
		fmt.Fprintln(os.Stderr, texts[l]["need_root"])
		os.Exit(1)
	}
	self, _ := os.Executable()
	if *inst == "" {
		*inst = filepath.Join(filepath.Dir(self), "fluid-ng-installer")
	}
	p := Paths{State: *state, Installer: *inst}
	m := &model{lang: l, L: texts[l], look: lk, auto: *themeF == "", w: 80, h: 24, paths: p, self: self, answers: *ans, zdir: *zdir}

	switch {
	case p.Locked():
		m.mode = mFollow
	case p.InstallerRunning():
		// Started by another way: the installer says so, and the screens leave it alone, as the screens of the script did.
		fmt.Fprintln(os.Stderr, texts[l]["running"])
		os.Exit(0)
	case installedAt(*zdir):
		pf, _ := ReadPrefill(*ans, offered)
		pkgs := Answers{Modules: pf.Modules}.Packages(offered)
		if pf.HasModules && modulesMissing(pkgs) {
			m.mode = mResume
			m.job = Job{Answers: *ans, Pkgs: pkgs, SkipInstall: true}
		} else {
			fmt.Fprintln(os.Stderr, texts[l]["installed"])
			os.Exit(0)
		}
	default:
		m.mode = mNew
	}
	m.prefill()
	if _, err := tea.NewProgram(m).Run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	os.Exit(m.exit)
}

// driveMain is the hidden command: the installation, apart from the terminal.
func driveMain(args []string) int {
	fs := flag.NewFlagSet("drive", flag.ExitOnError)
	state := fs.String("state", "", "")
	inst := fs.String("installer", "", "")
	ans := fs.String("answers", "", "")
	skip := fs.Bool("skip-install", false, "")
	lockFD := fs.Int("lock-fd", 0, "the descriptor of the lock the screens took")
	_ = fs.Parse(args)
	if *state == "" || *inst == "" || *ans == "" {
		fmt.Fprintln(os.Stderr, "drive: --state, --installer and --answers are needed")
		return 2
	}
	_ = syscall.Umask(0o077)
	held := adoptLock(*lockFD)
	return Paths{State: *state, Installer: *inst}.Drive(Job{Answers: *ans, Pkgs: fs.Args(), SkipInstall: *skip}, held)
}

// installedAt says whether Zimbra is installed, as the installer says it.
func installedAt(dir string) bool {
	st, err := os.Stat(filepath.Join(dir, "bin", "zmcontrol"))
	if err != nil || st.Mode()&0o111 == 0 {
		return false
	}
	f, err := os.Open(filepath.Join(dir, "conf", "localconfig.xml"))
	if err != nil {
		return false
	}
	f.Close()
	return true
}

// modulesMissing says whether one of the packages is not installed.
func modulesMissing(pkgs []string) bool {
	for _, p := range pkgs {
		out, err := exec.Command("dpkg-query", "-W", "-f=${db:Status-Abbrev}", p).Output()
		if err != nil || !strings.HasPrefix(string(out), "ii") {
			return true
		}
	}
	return false
}

// defaultHost is the name the machine says it has, when it is a full name that is not local.
func defaultHost() string {
	out, err := exec.Command("hostname", "-f").Output()
	if err != nil {
		return ""
	}
	h := strings.TrimSpace(string(out))
	if !strings.Contains(h, ".") || strings.HasPrefix(h, "localhost") || strings.HasSuffix(h, ".localdomain") {
		return ""
	}
	return h
}

// adoptLock takes the lock descriptor the screens handed down. Go does not close at exec a descriptor it was given at start: without
// the close-on-exec flag, the installer, install.sh and the daemons it starts would keep the lock for as long as they run.
func adoptLock(fd int) *os.File {
	if fd <= 0 {
		return nil
	}
	syscall.CloseOnExec(fd)
	return os.NewFile(uintptr(fd), "screens.lock")
}
