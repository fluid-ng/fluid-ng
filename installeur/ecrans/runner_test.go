package main

import (
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

func testPaths(t *testing.T) Paths {
	t.Helper()
	inst, err := filepath.Abs("testdata/fake-installer")
	if err != nil {
		t.Fatal(err)
	}
	return Paths{State: t.TempDir(), Installer: inst}
}

func readEvents(t *testing.T, p Paths) Progress {
	t.Helper()
	var pg Progress
	tl := &Tail{Path: p.Events()}
	evs, err := tl.Read()
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range evs {
		pg.Apply(e)
	}
	return pg
}

func TestDriveWholeInstallation(t *testing.T) {
	p := testPaths(t)
	if err := os.WriteFile(p.Events(), nil, 0o600); err != nil {
		t.Fatal(err)
	}
	ans := filepath.Join(p.State, "fluid-ng.conf")
	os.WriteFile(ans, []byte("HOSTNAME=mail.example.org\nDOMAIN=example.org\n"), 0o600)
	os.WriteFile(p.AnswersInstall(), []byte("HOSTNAME=mail.example.org\n"), 0o600)
	if rc := p.Drive(Job{Answers: ans, Pkgs: []string{"fluid-ng-front", "fluid-ng-2fa"}}, nil); rc != 0 {
		t.Fatalf("rc = %d", rc)
	}
	pg := readEvents(t, p)
	if pg.Done == nil || pg.Failed != nil {
		t.Fatalf("done = %v failed = %v", pg.Done, pg.Failed)
	}
	if pg.Done.URLs.Webmail != "https://mail.example.org/ng/" || !pg.Done.OldConsoleClosed {
		t.Fatalf("done = %+v", pg.Done)
	}
	var ids []string
	for _, s := range pg.Steps {
		ids = append(ids, s.ID+":"+s.State)
	}
	if got := strings.Join(ids, " "); got != "check:ok hosts:ok zimbra:ok configure:ok status:ok modules:ok" {
		t.Fatalf("steps = %s", got)
	}
	if p.Locked() {
		t.Fatal("the lock is still held")
	}
}

func TestDriveFailureKeepsInstallersReason(t *testing.T) {
	p := testPaths(t)
	t.Setenv("FAKE_FAIL", "modules")
	os.WriteFile(p.Events(), nil, 0o600)
	ans := filepath.Join(p.State, "a")
	os.WriteFile(ans, []byte("X=1\n"), 0o600)
	os.WriteFile(p.AnswersInstall(), []byte("X=1\n"), 0o600)
	if rc := p.Drive(Job{Answers: ans, Pkgs: []string{"fluid-ng-front"}}, nil); rc == 0 {
		t.Fatal("rc 0 after a failure")
	}
	pg := readEvents(t, p)
	if pg.Failed == nil || pg.Failed.Reason != "repo_unreachable" || pg.Failed.Step != "modules" || !pg.Failed.Resume {
		t.Fatalf("failed = %+v", pg.Failed)
	}
}

func TestDriveSaysItselfWhenTheInstallerSaidNothing(t *testing.T) {
	p := testPaths(t)
	t.Setenv("FAKE_FAIL", "")
	os.WriteFile(p.Events(), nil, 0o600)
	ans := filepath.Join(p.State, "a")
	os.WriteFile(ans, []byte("X=1\n"), 0o600)
	// an installer that dies without a word
	p.Installer = "/bin/false"
	p.Drive(Job{Answers: ans, SkipInstall: true}, nil)
	pg := readEvents(t, p)
	if pg.Failed == nil || pg.Failed.Reason != "error" || pg.Failed.Step != "configure" {
		t.Fatalf("failed = %+v", pg.Failed)
	}
}

func TestSkipInstallAndNoModules(t *testing.T) {
	p := Paths{State: "/s", Installer: "/i"}
	got := p.Stages(Job{Answers: "/a", SkipInstall: true})
	if len(got) != 2 || got[0].Args[0] != "configure" || got[1].Args[0] != "status" {
		t.Fatalf("stages = %+v", got)
	}
	got = p.Stages(Job{Answers: "/a", Pkgs: []string{"p1", "p2"}})
	if len(got) != 4 || got[0].Args[0] != "install" || got[1].Args[0] != "apt-modules" || got[1].Args[2] != "p1" {
		t.Fatalf("stages = %+v", got)
	}
}

func TestLockedWhileDriving(t *testing.T) {
	p := testPaths(t)
	t.Setenv("FAKE_SLEEP", "1")
	os.WriteFile(p.Events(), nil, 0o600)
	ans := filepath.Join(p.State, "a")
	os.WriteFile(ans, []byte("X=1\n"), 0o600)
	done := make(chan int)
	go func() { done <- p.Drive(Job{Answers: ans, SkipInstall: true}, nil) }()
	seen := false
	for i := 0; i < 30 && !seen; i++ {
		time.Sleep(100 * time.Millisecond)
		seen = p.Locked()
	}
	if !seen {
		t.Fatal("never locked while the driver ran")
	}
	<-done
	if p.Locked() {
		t.Fatal("still locked afterwards")
	}
}

func TestCapture(t *testing.T) {
	p := testPaths(t)
	out, rc, evs, err := p.Capture("check", "/dev/null")
	if err != nil || rc != 0 || !strings.Contains(out, "Ubuntu") || len(evs) != 2 {
		t.Fatalf("out=%q rc=%d evs=%d err=%v", out, rc, len(evs), err)
	}
	t.Setenv("FAKE_HOSTS", "refuse")
	out, rc, _, _ = p.Capture("hosts-plan", "/dev/null")
	if rc != 1 || !strings.Contains(out, "refused") {
		t.Fatalf("out=%q rc=%d", out, rc)
	}
	// no capture file is left behind
	if m, _ := filepath.Glob(filepath.Join(p.State, "events-capture-*")); len(m) != 0 {
		t.Fatalf("left behind: %v", m)
	}
}

func TestCleanTakesControlsOut(t *testing.T) {
	got := clean("a\x1b[31mred\x1b[0m\x07b\x1b]0;title\x07c\u009bd\x7fe\tf\r\ng")
	if want := "aredbcde\tf\n\ng"; got != want {
		t.Fatalf("clean = %q, want %q", got, want)
	}
}

func TestAcquireIsExclusive(t *testing.T) {
	p := testPaths(t)
	a, err := p.Acquire()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := p.Acquire(); err != ErrBusy {
		t.Fatalf("second Acquire = %v, want ErrBusy", err)
	}
	if !p.Locked() {
		t.Fatal("not locked while held")
	}
	a.Close()
	if p.Locked() {
		t.Fatal("locked after release")
	}
	b, err := p.Acquire()
	if err != nil {
		t.Fatal(err)
	}
	b.Close()
}

// A second screen that starts the installation while a driver runs touches neither the answers nor the events, and follows.
func TestLaunchWhileRunningFollowsAndWritesNothing(t *testing.T) {
	p := testPaths(t)
	held, err := p.Acquire()
	if err != nil {
		t.Fatal(err)
	}
	defer held.Close()
	ans := filepath.Join(p.State, "fluid-ng.conf")
	if err := os.WriteFile(ans, []byte("HOSTNAME=a.example.org\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p.Events(), []byte("{\"v\":1,\"ev\":\"step\",\"step\":\"zimbra\",\"state\":\"start\"}\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	m := &model{L: texts["en"], lang: "en", paths: p, answers: ans, mode: mNew, zdir: filepath.Join(p.State, "nozimbra")}
	m.prefill()
	m.host, m.domain, m.mods = "b.example.org", "example.org", []string{"front"}
	m.launch()
	if m.mode != mFollow || m.step != stRun {
		t.Fatalf("mode = %v step = %v", m.mode, m.step)
	}
	b, _ := os.ReadFile(ans)
	if string(b) != "HOSTNAME=a.example.org\n" {
		t.Fatalf("the answers were rewritten: %q", b)
	}
	ev, _ := os.ReadFile(p.Events())
	if !strings.Contains(string(ev), "zimbra") {
		t.Fatalf("the events were emptied: %q", ev)
	}
}

func TestFinishAnswers(t *testing.T) {
	p := testPaths(t)
	ans := filepath.Join(p.State, "fluid-ng.conf")
	m := &model{paths: p, answers: ans, mods: []string{"front", "admin"}}
	os.WriteFile(ans, []byte("HOSTNAME=a.example.org\nOPEN_CONSOLE=no\n"), 0o644)
	if err := m.finishAnswers(); err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(ans)
	if !strings.Contains(string(b), "FIREWALL=yes") || !strings.Contains(string(b), "OPEN_CONSOLE=no") || strings.Contains(string(b), "ngadmin") {
		t.Fatalf("answers = %q", b)
	}
	if st, _ := os.Stat(ans); st.Mode().Perm() != 0o600 {
		t.Fatalf("mode = %v", st.Mode().Perm())
	}
	// no admin module: the console is left alone
	m.mods = []string{"front"}
	os.WriteFile(ans, []byte("HOSTNAME=a.example.org\n"), 0o600)
	m.finishAnswers()
	b, _ = os.ReadFile(ans)
	if strings.Contains(string(b), "OPEN_CONSOLE") {
		t.Fatalf("answers = %q", b)
	}
	// admin ticked, nothing said: ngadmin
	m.mods = []string{"admin"}
	m.finishAnswers()
	b, _ = os.ReadFile(ans)
	if !strings.Contains(string(b), "OPEN_CONSOLE=ngadmin") {
		t.Fatalf("answers = %q", b)
	}
}

func TestLaunchWritesAnswersAndTheInstallFileAndStartsTheDriver(t *testing.T) {
	p := testPaths(t)
	self, err := filepath.Abs("testdata/fake-self")
	if err != nil {
		t.Fatal(err)
	}
	ans := filepath.Join(p.State, "fluid-ng.conf")
	m := &model{L: texts["en"], lang: "en", paths: p, self: self, answers: ans, mode: mNew, zdir: filepath.Join(p.State, "nozimbra")}
	m.prefill()
	m.host, m.domain, m.mods = "mail.example.org", "example.org", []string{"front", "admin"}
	m.launch()
	if m.step != stRun || m.mode != mNew {
		t.Fatalf("step = %v mode = %v", m.step, m.mode)
	}
	b, _ := os.ReadFile(ans)
	for _, w := range []string{"HOSTNAME=mail.example.org", "DOMAIN=example.org", "FIREWALL=yes", "OPEN_CONSOLE=ngadmin", "MODULES=fluid-ng-front fluid-ng-admin fluid-ng-2fa"} {
		if !strings.Contains(string(b), w) {
			t.Fatalf("answers lack %q: %q", w, b)
		}
	}
	ai, _ := os.ReadFile(p.AnswersInstall())
	if strings.Contains(string(ai), "MODULES") || strings.Contains(string(ai), "OPEN_CONSOLE") || !strings.Contains(string(ai), "HOSTNAME=mail.example.org") {
		t.Fatalf("answers-install = %q", ai)
	}
	// the driver was started with the lock, and the screens let go of theirs
	for i := 0; i < 100 && p.Locked(); i++ {
		time.Sleep(100 * time.Millisecond)
	}
	if p.Locked() {
		t.Fatal("the driver never ended")
	}
	// A retry takes the file as it is: a correction made by hand stays.
	os.WriteFile(ans, append(b, []byte("MIN_RAM_MB=1000\n")...), 0o600)
	m.fresh = true
	m.launch()
	b, _ = os.ReadFile(ans)
	if !strings.Contains(string(b), "MIN_RAM_MB=1000") {
		t.Fatalf("the retry rewrote the file: %q", b)
	}
}

func TestEventsFileEmptiedIsReadAgain(t *testing.T) {
	p := testPaths(t)
	os.WriteFile(p.Events(), []byte("{\"v\":1,\"ev\":\"note\",\"note\":\"one\"}\n"), 0o600)
	tl := &Tail{Path: p.Events()}
	if evs, _ := tl.Read(); len(evs) != 1 {
		t.Fatalf("first read: %d", len(evs))
	}
	os.WriteFile(p.Events(), []byte("{\"v\":1,\"ev\":\"note\",\"note\":\"two\"}\n"), 0o600)
	os.WriteFile(p.Events(), nil, 0o600)
	os.WriteFile(p.Events(), []byte("{\"v\":1,\"ev\":\"note\"}\n"), 0o600)
	if evs, _ := tl.Read(); len(evs) != 1 {
		t.Fatalf("after the file was emptied: %d", len(evs))
	}
}

func TestDropKeys(t *testing.T) {
	got := string(dropKeys([]byte("A=1\nMODULES=x\n  OPEN_CONSOLE=no\n#MODULES=y\nB=2"), "MODULES", "OPEN_CONSOLE"))
	if got != "A=1\n#MODULES=y\nB=2" {
		t.Fatalf("got %q", got)
	}
}

// The lock handed to the driver by descriptor must not pass on to the installer.
func TestHandedLockDoesNotLeakToTheInstaller(t *testing.T) {
	p := testPaths(t)
	os.WriteFile(p.Events(), nil, 0o600)
	fd, err := syscall.Open(p.Lock(), syscall.O_CREAT|syscall.O_RDWR, 0o600) // no close-on-exec, as a descriptor handed at start
	if err != nil {
		t.Fatal(err)
	}
	if err := syscall.Flock(fd, syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		t.Fatal(err)
	}
	ans := filepath.Join(p.State, "a")
	os.WriteFile(ans, []byte("X=1\n"), 0o600)
	held := adoptLock(fd)
	if rc := p.Drive(Job{Answers: ans, SkipInstall: true}, held); rc != 0 {
		t.Fatalf("rc = %d: the installer saw the lock", rc)
	}
}

func TestCleanTakesInvalidBytesOut(t *testing.T) {
	if got := clean("a\x9bb"); got != "ab" {
		t.Fatalf("clean = %q", got)
	}
}

// The install command says "done" when it is through, with the modules still to come: the screens end on the driver's end alone.
func TestDoneBeforeTheDriversEndDoesNotEndTheScreens(t *testing.T) {
	p := testPaths(t)
	w := func(lines ...string) {
		f, _ := os.OpenFile(p.Events(), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
		for _, l := range lines {
			f.WriteString(l + "\n")
		}
		f.Close()
	}
	m := &model{L: texts["en"], lang: "en", paths: p, answers: filepath.Join(p.State, "a"), mode: mFollow, step: stRun}
	m.prefill()
	m.launched = time.Now()
	w(`{"v":1,"ev":"driver","state":"stage","stage":"zimbra"}`, `{"v":1,"ev":"step","step":"zimbra","state":"ok"}`,
		`{"v":1,"ev":"done","urls":{"webmail":"https://a/ng/"}}`, `{"v":1,"ev":"driver","state":"stage","stage":"modules"}`)
	m.onTick()
	if m.step != stRun {
		t.Fatalf("ended on the first done: step = %v", m.step)
	}
	if got := []string{m.stateOf(0), m.stateOf(1), m.stateOf(2), m.stateOf(3)}; strings.Join(got, ",") != "ok,ok,start," {
		t.Fatalf("groups = %v", got)
	}
	w(`{"v":1,"ev":"driver","state":"stage","stage":"status"}`, `{"v":1,"ev":"done","urls":{"webmail":"https://a/ng/","console":"https://a:9071/ngadmin/"}}`, `{"v":1,"ev":"driver","state":"end","rc":0}`)
	m.onTick()
	if m.step != stEnd || m.prog.Done == nil || m.prog.Done.URLs.Console == "" {
		t.Fatalf("step = %v done = %+v", m.step, m.prog.Done)
	}
}

// A failure in a later stage, after the install command said "done", is a failure.
func TestFailureAfterAnEarlyDoneIsAFailure(t *testing.T) {
	p := testPaths(t)
	os.WriteFile(p.Events(), []byte(`{"v":1,"ev":"driver","state":"stage","stage":"zimbra"}
{"v":1,"ev":"done","urls":{"webmail":"https://a/ng/"}}
{"v":1,"ev":"driver","state":"stage","stage":"modules"}
{"v":1,"ev":"fail","step":"modules","reason":"repo_unreachable","resume":true}
{"v":1,"ev":"driver","state":"end","rc":1}
`), 0o600)
	m := &model{L: texts["en"], lang: "en", paths: p, answers: filepath.Join(p.State, "a"), mode: mFollow, step: stRun}
	m.prefill()
	m.onTick()
	if m.step != stEnd || m.prog.Failed == nil || m.prog.Failed.Reason != "repo_unreachable" {
		t.Fatalf("step = %v failed = %+v", m.step, m.prog.Failed)
	}
	if got := m.stateOf(2); got != "fail" {
		t.Fatalf("modules group = %q", got)
	}
}

func TestAdminAccount(t *testing.T) {
	p := testPaths(t)
	ans := filepath.Join(p.State, "a")
	m := &model{answers: ans}
	os.WriteFile(ans, []byte("DOMAIN=example.org\n"), 0o600)
	if got := m.adminAccount(); got != "admin@example.org" {
		t.Fatalf("got %q", got)
	}
	os.WriteFile(ans, []byte("DOMAIN=example.org\nADMIN=root@mail.example.org\n"), 0o600)
	if got := m.adminAccount(); got != "root@mail.example.org" {
		t.Fatalf("got %q", got)
	}
	os.WriteFile(ans, []byte("DOMAIN=example.org\nADMIN=boss\n"), 0o600)
	if got := m.adminAccount(); got != "boss" {
		t.Fatalf("got %q", got)
	}
	m.domain = "typed.org"
	os.WriteFile(ans, []byte(""), 0o600)
	if got := m.adminAccount(); got != "admin@typed.org" {
		t.Fatalf("got %q", got)
	}
}

func TestReasonOfFrenchNeverEnglish(t *testing.T) {
	m := &model{lang: "fr"}
	why, do := m.reasonOf(&Event{Reason: "something_new", ReasonEN: "the thing broke in English", HintEN: "do it in English"})
	if strings.Contains(why, "English") || strings.Contains(do, "English") || why == "" || do == "" {
		t.Fatalf("%q / %q", why, do)
	}
	why, _ = m.reasonOf(&Event{Reason: "repo_unsigned", ReasonEN: "the repository is not signed"})
	if why != "Le dépôt n'est pas signé par la clé attendue." {
		t.Fatalf("%q", why)
	}
	en := &model{lang: "en"}
	if why, _ := en.reasonOf(&Event{Reason: "something_new", ReasonEN: "the thing broke"}); why != "the thing broke" {
		t.Fatalf("%q", why)
	}
}

func TestReadsLog(t *testing.T) {
	for _, r := range []string{"installsh_stopped", "installsh_failed", "error", "", "never_heard"} {
		if !readsLog(&Event{Reason: r}) {
			t.Fatalf("%q should show the log", r)
		}
	}
	for _, r := range []string{"repo_unsigned", "disk_full", "repo_403", "repo_404", "dns"} {
		if readsLog(&Event{Reason: r}) {
			t.Fatalf("%q should not", r)
		}
	}
}

func TestAdminAccountFromDone(t *testing.T) {
	m := &model{answers: filepath.Join(t.TempDir(), "none")}
	m.prog.Done = &Event{Ev: "done", Admin: "root@mail.example.org"}
	if got := m.adminAccount(); got != "root@mail.example.org" {
		t.Fatalf("got %q", got)
	}
}

// A module that takes over something Zimbra did says what is lost when it is left out of the choice.
func TestSummarySaysWhatAnUntickedModuleLeavesOut(t *testing.T) {
	for _, lang := range []string{"en", "fr"} {
		m := &model{L: texts[lang], lang: lang, mods: []string{"front", "admin"}, host: "mail.example.org", domain: "example.org", w: 100, h: 40}
		s := m.summary()
		for _, k := range []string{"no_spell", "no_convert"} {
			if !strings.Contains(s, mdEscape(m.t(k))) {
				t.Errorf("%s: %s missing from the summary", lang, k)
			}
		}
		m.mods = offered
		if s := m.summary(); strings.Contains(s, mdEscape(m.t("no_spell"))) || strings.Contains(s, mdEscape(m.t("no_convert"))) {
			t.Errorf("%s: said with every module ticked", lang)
		}
	}
}
