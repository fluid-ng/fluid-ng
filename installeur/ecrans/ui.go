package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"regexp"
	"slices"
	"strings"
	"time"

	tea "charm.land/bubbletea/v2"
	"charm.land/huh/v2"
	"charm.land/lipgloss/v2"
)

type step int

const (
	stFile step = iota - 1
	stCheck
	stName
	stModules
	stSummary
	stRun
	stEnd
	nSteps = int(stEnd) // the steps the list shows; the end is not one
)

type mode int

const (
	mNew    mode = iota // a first installation, from the questions
	mFollow             // an installation is running: follow it
	mResume             // Zimbra is there and modules are missing: the rest of the installation, without the questions
)

type model struct {
	L     map[string]string
	lang  string
	look  look
	auto  bool
	w, h  int
	step  step
	form  *huh.Form
	frame int

	paths   Paths
	self    string
	answers string
	zdir    string
	mode    mode
	job     Job
	exit    int

	asking       bool
	quitRun      bool
	pf           Prefill
	fresh        bool
	fileChoice   string
	host, domain string
	mods         []string
	confirm      bool
	written      bool // the answers file is written: a retry takes it as it is

	// the check and the summary
	busy     bool
	chkOut   string
	chkRC    int
	chkEv    []Event
	chkDone  bool
	chkUp    int // how far up from its end the check's output is shown
	hostsOut string
	hostsRC  int
	hostsErr bool

	// the installation
	tail       Tail
	prog       Progress
	weights    map[string]float64
	startedAt  time.Time
	launched   time.Time
	stepSince  map[string]time.Time
	stage      string // the command the driver is at: zimbra, modules, configure, status
	stageSince time.Time
	ended      bool
	endRC      int
	showLog    bool
	tstart     time.Time
	finish     time.Time
	failStep   int
}

type tick time.Time

func doTick() tea.Cmd {
	return tea.Tick(400*time.Millisecond, func(t time.Time) tea.Msg { return tick(t) })
}

type checkMsg struct {
	out string
	rc  int
	evs []Event
	err error
}
type hostsMsg struct {
	out string
	rc  int
	err error
}
type planMsg struct{ weights map[string]float64 }

var ctrl = regexp.MustCompile(`\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|[\x00-\x08\x0b-\x1f\x7f\x{80}-\x{9f}]`)

// clean keeps what a script printed from taking over the terminal: no escape sequence, no control character.
func clean(s string) string {
	return ctrl.ReplaceAllString(strings.ToValidUTF8(strings.ReplaceAll(s, "\r", "\n"), ""), "")
}

// prefill sets the answers the screens start from: the answers file when there is one, else what the machine says.
func (m *model) prefill() {
	m.failStep = -1
	m.weights = map[string]float64{"check": 30, "hosts": 2, "zimbra": 1800, "modules": 240, "configure": 360, "status": 60}
	m.stepSince = map[string]time.Time{}
	m.pf, _ = ReadPrefill(m.answers, offered)
	m.tail = Tail{Path: m.paths.Events()}
	m.setDefaults()
}

func (m *model) setDefaults() {
	m.host, m.domain = defaultHost(), ""
	m.mods = append([]string(nil), offered...)
	if m.pf.Exists && !m.fresh {
		if m.pf.Host != "" {
			m.host = m.pf.Host
		}
		if m.pf.Domain != "" {
			m.domain = m.pf.Domain
		}
		if m.pf.HasModules {
			m.mods = m.pf.Modules
		}
	}
	if m.domain == "" && strings.Contains(m.host, ".") {
		m.domain = m.host[strings.Index(m.host, ".")+1:]
	}
}

func (m *model) Init() tea.Cmd {
	var cmds []tea.Cmd
	if m.auto {
		cmds = append(cmds, tea.RequestBackgroundColor)
	}
	switch m.mode {
	case mFollow:
		cmds = append(cmds, m.enter(stRun))
	case mResume:
		cmds = append(cmds, m.launch())
	default:
		if m.pf.Exists {
			cmds = append(cmds, m.enter(stFile))
		} else {
			cmds = append(cmds, m.enter(stCheck))
		}
	}
	return tea.Batch(cmds...)
}

// baseAnswers is the file the installer reads for its checks and its plan: the answers file's keys but the modules and the console's
// opening, with the name, the domain and the firewall of the screens.
func (m *model) baseAnswers(withNames bool) (string, error) {
	var b []byte
	if m.pf.Exists && !m.fresh {
		b, _ = os.ReadFile(m.answers)
	}
	b = dropKeys(b, "MODULES", "OPEN_CONSOLE")
	if withNames && m.host != "" {
		b = setKey(b, "HOSTNAME", m.host)
		b = setKey(b, "DOMAIN", m.domain)
	}
	if getKey(b, "FIREWALL") == "" {
		b = setKey(b, "FIREWALL", "yes")
	}
	if err := os.MkdirAll(m.paths.State, 0o700); err != nil {
		return "", err
	}
	f := m.paths.State + "/answers-screens"
	return f, os.WriteFile(f, b, 0o600)
}

// dropKeys takes the active lines of the keys out of an answers file's content.
func dropKeys(b []byte, keys ...string) []byte {
	var out []string
	for _, l := range strings.Split(string(b), "\n") {
		drop := false
		for _, k := range keys {
			if keyLine(k).MatchString(l) {
				drop = true
			}
		}
		if !drop {
			out = append(out, l)
		}
	}
	return []byte(strings.Join(out, "\n"))
}

func (m *model) runCheck() tea.Cmd {
	m.busy, m.chkDone, m.chkOut, m.chkUp = true, false, "", 0
	return func() tea.Msg {
		f, err := m.baseAnswers(m.host != "")
		if err != nil {
			return checkMsg{err: err}
		}
		out, rc, evs, err := m.paths.Capture("check", f)
		return checkMsg{out, rc, evs, err}
	}
}

func (m *model) runHostsPlan() tea.Cmd {
	m.busy = true
	return func() tea.Msg {
		f, err := m.baseAnswers(true)
		if err != nil {
			return hostsMsg{err: err}
		}
		out, rc, _, err := m.paths.Capture("hosts-plan", f)
		return hostsMsg{out, rc, err}
	}
}

func (m *model) loadPlan() tea.Cmd {
	return func() tea.Msg {
		f, err := m.baseAnswers(true)
		if err != nil {
			return planMsg{}
		}
		out, rc, _, err := m.paths.Capture("plan", f)
		if err != nil || rc != 0 {
			return planMsg{}
		}
		var pl struct {
			Steps []struct {
				ID     string  `json:"id"`
				Weight float64 `json:"weight"`
			} `json:"steps"`
		}
		if json.Unmarshal([]byte(out[strings.Index(out+"{", "{"):]), &pl) != nil {
			return planMsg{}
		}
		w := map[string]float64{}
		for _, s := range pl.Steps {
			if s.Weight > 0 {
				w[s.ID] = s.Weight
			}
		}
		return planMsg{w}
	}
}

// enter prepares a screen.
func (m *model) enter(s step) tea.Cmd {
	m.step = s
	m.form = nil
	m.hostsErr = false
	var g *huh.Group
	switch s {
	case stFile:
		g = huh.NewGroup(huh.NewSelect[string]().Title(m.t("file_exists")).Description(fmt.Sprintf(m.t("file_exists_d"), m.answers)).
			Options(huh.NewOption(m.t("file_resume"), "resume"), huh.NewOption(m.t("file_again"), "again")).Value(&m.fileChoice))
	case stCheck:
		return tea.Batch(doTick(), m.runCheck())
	case stName:
		g = huh.NewGroup(
			huh.NewInput().Title(m.t("ask_host")).Description(m.t("ask_host_d")).Value(&m.host).Validate(m.validName),
			huh.NewInput().Title(m.t("ask_domain")).Description(m.t("ask_domain_d")).Value(&m.domain).Validate(m.validName))
	case stModules:
		var opts []huh.Option[string]
		for _, k := range offered {
			opts = append(opts, huh.NewOption(m.t("m_"+k), k).Selected(slices.Contains(m.mods, k)))
		}
		g = huh.NewGroup(huh.NewMultiSelect[string]().Title(m.t("ask_modules")).Description(m.t("ask_modules_d")).
			Options(opts...).Height(len(opts) + 2).Value(&m.mods).Validate(func(sel []string) error {
			if len(sel) == 0 {
				return fmt.Errorf("%s", m.t("none_sel"))
			}
			return nil
		}))
	case stSummary:
		return tea.Batch(doTick(), m.runHostsPlan())
	case stRun:
		m.tstart = time.Now()
		return tea.Batch(doTick(), m.loadPlan())
	}
	m.form = huh.NewForm(g).WithTheme(m.theme()).WithKeyMap(m.keymap()).WithWidth(m.bodyWidth()).WithHeight(m.bodyHeight()).WithShowHelp(false)
	return m.form.Init()
}

func (m *model) summaryForm() tea.Cmd {
	m.confirm = true
	g := huh.NewGroup(
		huh.NewNote().Title(m.t("t_sum")).Description(m.summary()),
		huh.NewConfirm().Title(m.t("ask_go")).Affirmative(m.t("install")).Negative(m.t("back")).Value(&m.confirm))
	m.form = huh.NewForm(g).WithTheme(m.theme()).WithKeyMap(m.keymap()).WithWidth(m.bodyWidth()).WithHeight(m.bodyHeight()).WithShowHelp(false)
	return m.form.Init()
}

func (m *model) summary() string {
	var mods []string
	for _, k := range offered {
		if slices.Contains(m.mods, k) {
			mods = append(mods, m.t("m_"+k))
		}
	}
	s := fmt.Sprintf("%s%s%s\n%s%s%s (%s %s)\n%s%s%s\n", m.t("s_name"), m.colon(), m.host, m.t("s_domain"), m.colon(), m.domain, m.t("s_admin"), m.adminAccount(), m.t("s_mods"), m.colon(), strings.Join(mods, ", "))
	// What Zimbra did by itself and these modules take over: unticked, it is said.
	for _, k := range []string{"spell", "convert"} {
		if !slices.Contains(m.mods, k) {
			s += m.t("no_"+k) + "\n"
		}
	}
	s += m.hostsBlock()
	return mdEscape(s) + "\n" + mdEscape(fmt.Sprintf(m.t("sum_time"), m.answers))
}

// hostsBlock says what the installation writes in the hosts file, from the installer's plan: the lines it takes out and puts in, in
// our words, then the installer's own notes as far as the window has room for them.
func (m *model) hostsBlock() string {
	var lines, notes []string
	for _, l := range strings.Split(strings.TrimSpace(clean(m.hostsOut)), "\n") {
		l = strings.TrimSpace(l)
		switch {
		case l == "":
		case strings.HasPrefix(l, "taken out:"):
			lines = append(lines, m.t("s_out")+strings.TrimPrefix(l, "taken out:"))
		case strings.HasPrefix(l, "put in:"):
			lines = append(lines, m.t("s_in")+strings.TrimPrefix(l, "put in:"))
		default:
			notes = append(notes, l)
		}
	}
	if len(lines) == 0 && len(notes) == 0 {
		return ""
	}
	out := m.t("s_hosts") + strings.TrimRight(m.colon(), " ") + "\n"
	for _, l := range lines {
		out += "  " + l + "\n"
	}
	room := m.bodyHeight() - 16 - len(lines)
	for _, k := range []string{"spell", "convert"} {
		if !slices.Contains(m.mods, k) {
			room--
		}
	}
	for _, n := range notes {
		h := strings.Count(wrap(n, m.bodyWidth()-4), "\n") + 1
		if room < h {
			break
		}
		room -= h
		out += "  " + n + "\n"
	}
	return out
}

// mdEscape keeps the form's note, which reads Markdown, from taking an underscore or a star of a script's text for emphasis.
func mdEscape(s string) string {
	return strings.NewReplacer("_", "\\_", "*", "\\*", "`", "\\`").Replace(s)
}

func (m *model) validName(s string) error {
	s = strings.TrimSpace(s)
	if !validHost.MatchString(s) {
		return fmt.Errorf(m.t("bad_name"), s)
	}
	return nil
}

var validHost = regexp.MustCompile(`^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$`)

// launch takes the lock of the screens, writes the answers (a first installation) and starts the driver. The lock comes first: with
// another installation at work, nothing is written and the screens follow that one.
func (m *model) launch() tea.Cmd {
	lock, err := m.paths.Acquire()
	if errors.Is(err, ErrBusy) {
		m.mode = mFollow
		return m.enter(stRun)
	}
	if err != nil {
		m.failLocal(err.Error())
		return nil
	}
	defer lock.Close()
	if m.mode == mNew && !m.written {
		a := Answers{Host: strings.TrimSpace(m.host), Domain: strings.TrimSpace(m.domain), Modules: m.mods}
		// What the script's screens checked once the file was written (tui_load_ok) is the installer's own check at the next step: the
		// check before this screen read every key but MODULES and OPEN_CONSOLE, which the configure step reads.
		if err := Write(m.answers, a, m.pf.Extra, m.fresh, offered, time.Now()); err != nil {
			m.failLocal(fmt.Sprintf("%s: %v", m.answers, err))
			return nil
		}
		if err := m.finishAnswers(); err != nil {
			m.failLocal(err.Error())
			return nil
		}
		// A retry starts from the file as it is then: what the administrator corrected by hand stays.
		m.written = true
		m.job = Job{Answers: m.answers, Pkgs: a.Packages(offered)}
	}
	m.job.SkipInstall = installedAt(m.zdir)
	if !m.job.SkipInstall {
		b, err := os.ReadFile(m.answers)
		if err == nil {
			err = os.MkdirAll(m.paths.State, 0o700)
		}
		if err == nil {
			err = os.WriteFile(m.paths.AnswersInstall(), dropKeys(b, "MODULES", "OPEN_CONSOLE"), 0o600)
		}
		if err != nil {
			m.failLocal(err.Error())
			return nil
		}
	}
	if err := m.paths.StartDriver(m.self, m.job, lock); err != nil {
		m.failLocal(err.Error())
		return nil
	}
	m.launched = time.Now()
	m.ended, m.prog, m.tail = false, Progress{}, Tail{Path: m.paths.Events()}
	m.startedAt, m.finish = time.Time{}, time.Time{}
	m.stepSince = map[string]time.Time{}
	m.stage, m.stageSince = "", time.Time{}
	m.failStep = -1
	return m.enter(stRun)
}

// failLocal shows a failure of the screens themselves, before the installer was asked anything.
func (m *model) failLocal(msg string) {
	m.prog = Progress{Failed: &Event{Ev: "fail", Reason: "error", ReasonEN: msg}}
	m.ended = true
	m.step = stEnd
	m.failStep = int(stRun)
}

// finishAnswers adds what the screens do not ask: the firewall on, and the console open to all, when the file says nothing else.
func (m *model) finishAnswers() error {
	b, err := os.ReadFile(m.answers)
	if err != nil {
		return err
	}
	if getKey(b, "FIREWALL") == "" {
		b = setKey(b, "FIREWALL", "yes")
	}
	if getKey(b, "OPEN_CONSOLE") == "" && slices.Contains(m.mods, "admin") {
		b = setKey(b, "OPEN_CONSOLE", "ngadmin")
	}
	tmp := m.answers + ".new"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, m.answers)
}

func (m *model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch v := msg.(type) {
	case tea.BackgroundColorMsg:
		m.look.dark = v.IsDark()
		return m, nil
	case tea.WindowSizeMsg:
		m.w, m.h = v.Width, v.Height
		if m.form != nil {
			m.form = m.form.WithWidth(m.bodyWidth()).WithHeight(m.bodyHeight())
		}
		return m, nil
	case checkMsg:
		m.busy, m.chkDone, m.chkOut, m.chkRC, m.chkEv = false, true, clean(v.out), v.rc, v.evs
		if v.err != nil {
			m.chkRC, m.chkOut = 1, v.err.Error()
		}
		m.failStep = -1
		if m.chkRC != 0 {
			m.failStep = int(stCheck)
		}
		return m, nil
	case hostsMsg:
		m.busy, m.hostsOut, m.hostsRC = false, v.out, v.rc
		if v.err != nil {
			m.hostsRC, m.hostsOut = 1, v.err.Error()
		}
		if m.hostsRC != 0 {
			m.hostsErr = true
			return m, nil
		}
		return m, m.summaryForm()
	case planMsg:
		for k, w := range v.weights {
			m.weights[k] = w
		}
		return m, nil
	case tea.KeyPressMsg:
		if v.String() == "ctrl+c" {
			return m, tea.Quit
		}
		if m.asking || m.quitRun {
			if v.String() == "y" || v.String() == "o" {
				return m, tea.Quit
			}
			m.asking, m.quitRun = false, false
			return m, nil
		}
	case tick:
		m.frame++
		return m.onTick()
	}
	switch m.step {
	case stCheck:
		if k, ok := msg.(tea.KeyPressMsg); ok {
			switch k.String() {
			case "enter":
				if m.chkDone && m.chkRC == 0 {
					return m, m.enter(stName)
				}
			case "r":
				if m.chkDone && m.chkRC != 0 {
					return m, m.runCheck()
				}
			case "l":
				m.showLog, m.chkUp = !m.showLog, 0
			case "up", "k":
				m.chkUp++
			case "down", "j":
				m.chkUp-- // window keeps it within the output
			case "pgup":
				m.chkUp += max(m.h/2, 1)
			case "pgdown":
				m.chkUp -= max(m.h/2, 1)
			case "q", "esc":
				m.asking = true
			}
		}
		return m, nil
	case stSummary:
		if m.hostsErr {
			if k, ok := msg.(tea.KeyPressMsg); ok && (k.String() == "enter" || k.String() == "esc") {
				return m, m.enter(stName)
			}
			return m, nil
		}
	case stRun:
		if k, ok := msg.(tea.KeyPressMsg); ok {
			switch k.String() {
			case "l", "L":
				m.showLog = !m.showLog
			case "q":
				m.quitRun = true
			}
		}
		return m, nil
	case stEnd:
		if k, ok := msg.(tea.KeyPressMsg); ok {
			switch k.String() {
			case "l", "L":
				m.showLog = !m.showLog
			case "enter", "q":
				if m.prog.Failed != nil {
					m.exit = 1
				}
				return m, tea.Quit
			case "r":
				if m.prog.Failed != nil && m.prog.Failed.Resume && m.mode != mFollow {
					m.showLog = false
					return m, m.launch()
				}
			}
		}
		return m, nil
	}
	if m.form == nil {
		return m, nil
	}
	f, cmd := m.form.Update(msg)
	m.form = f.(*huh.Form)
	switch m.form.State {
	case huh.StateAborted:
		switch m.step {
		case stFile:
			m.asking = true
			return m, m.enter(stFile)
		case stName:
			return m, m.enter(stCheck)
		}
		return m, m.enter(m.step - 1)
	case huh.StateCompleted:
		switch m.step {
		case stFile:
			m.fresh = m.fileChoice == "again"
			m.setDefaults()
			return m, m.enter(stCheck)
		case stSummary:
			if !m.confirm {
				return m, m.enter(stModules)
			}
			return m, m.launch()
		}
		return m, m.enter(m.step + 1)
	}
	return m, cmd
}

// onTick follows the installation: the events it has written, and the driver's end.
func (m *model) onTick() (tea.Model, tea.Cmd) {
	if m.step != stRun {
		if m.step == stCheck || m.step == stSummary {
			return m, doTick()
		}
		return m, nil
	}
	// The lock is read first, then the events: a driver that writes its end and lets the lock go between the two reads is seen by its
	// end, never by the free lock alone.
	free := !m.paths.Locked()
	evs, _ := m.tail.Read()
	for _, e := range evs {
		m.prog.Apply(e)
		switch {
		case e.Ev == "driver" && e.State == "end":
			m.ended, m.endRC = true, e.RC
		case e.Ev == "driver" && e.State == "stage":
			m.stage, m.stageSince = e.Stage, e.T
		case e.Ev == "step" && e.State == "start":
			if _, ok := m.stepSince[e.Step]; !ok {
				m.stepSince[e.Step] = e.T
			}
		}
		if m.startedAt.IsZero() && !e.T.IsZero() {
			m.startedAt = e.T
		}
	}
	// A driver that is gone without a word: nothing was said and the lock is free, once the time it takes to start has passed.
	if !m.ended && time.Since(m.launchedOrStart()) > 10*time.Second && free {
		m.ended, m.endRC = true, 1
	}
	switch {
	case m.ended && m.endRC == 0 && m.prog.Done != nil:
		// The install command says "done" when it is through, with the modules still to come: only the driver's end settles it.
		m.finish = time.Now()
		m.step = stEnd
		return m, nil
	case m.ended:
		if m.prog.Failed == nil || m.endRC == 0 {
			m.prog.Failed = &Event{Ev: "fail", Reason: "error", ReasonEN: "the installation stopped without saying why", Resume: true}
		}
		m.failStep = int(stRun)
		m.step = stEnd
		return m, nil
	}
	return m, doTick()
}

func (m *model) launchedOrStart() time.Time {
	if !m.launched.IsZero() {
		return m.launched
	}
	return m.tstart
}

func (m *model) View() tea.View {
	v := tea.NewView(m.render())
	v.AltScreen = true
	return v
}

func (m *model) bodyHeight() int { return max(6, m.h-5) }

func (m *model) bodyWidth() int {
	w := m.w - 2
	if w > 100 {
		w = 100
	}
	if w < 20 {
		w = 20
	}
	return w
}

func (m *model) helpLine() string {
	k := map[step]string{stName: "help_name", stModules: "help_mods", stSummary: "help_sum", stFile: "help_file"}[m.step]
	return m.keys(m.t(k))
}

// keys puts the names of the arrow keys in a text.
func (m *model) keys(s string) string {
	ud, lr := "up/down", "left/right"
	if m.look.uni {
		ud, lr = "↑/↓", "←/→"
	}
	return strings.NewReplacer("{ud}", ud, "{lr}", lr).Replace(s)
}

func (m *model) t(k string) string {
	if s, ok := m.L[k]; ok {
		return s
	}
	return k
}

func wrap(s string, w int) string { return lipgloss.NewStyle().Width(w).Render(s) }

// colon is the colon of a label: French puts a space before it.
func (m *model) colon() string {
	if m.lang == "fr" {
		return " : "
	}
	return ": "
}
