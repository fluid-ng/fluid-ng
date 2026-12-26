package main

import (
	"fmt"
	"os"
	"strings"
	"time"

	"charm.land/lipgloss/v2"
)

func (m *model) render() string {
	if m.w < 40 || m.h < 12 {
		return wrap(m.t("small"), m.w)
	}
	w := m.bodyWidth()
	lk := m.look
	var b strings.Builder
	b.WriteString(m.header(w))
	b.WriteString(lk.c("dim", false, strings.Repeat(lk.sym("rule"), w)) + "\n")
	switch {
	case m.asking:
		b.WriteString(wrap(m.t("quit_ask")+" ("+m.t("yn")+")", w) + "\n")
	case m.quitRun:
		b.WriteString(wrap(m.t("quit_run")+" ("+m.t("yn")+")", w) + "\n")
	case m.step == stCheck:
		b.WriteString(m.checkView(w))
	case m.step == stSummary && m.hostsErr:
		b.WriteString(lk.c("bad", true, lk.sym("fail")+" "+m.t("hosts_refused")) + "\n\n" + wrap(clean(m.hostsOut), w) + "\n\n" + lk.c("dim", false, m.t("help_hosts")) + "\n")
	case m.step == stSummary && m.form == nil:
		b.WriteString(lk.c("dim", false, m.spin()+" "+m.t("checking")) + "\n")
	case m.step == stRun:
		b.WriteString(m.runView(w))
	case m.step == stEnd:
		b.WriteString(m.endView(w))
	case m.form != nil:
		b.WriteString(m.form.View() + "\n" + lk.c("dim", false, wrap(m.helpLine(), w)))
	}
	return b.String()
}

func (m *model) spin() string { return m.look.spin(m.frame) }

func (m *model) header(w int) string {
	lk := m.look
	names := []string{"s_check", "s_nameh", "s_modsh", "s_sumh", "s_run"}
	cur := max(int(m.step), 0)
	if m.step == stEnd {
		cur = nSteps
	}
	var parts []string
	for i, k := range names {
		label := m.t(k)
		switch {
		case i == m.failStep:
			label = lk.c("bad", true, label)
		case i == cur:
			label = lk.c("text", true, label)
		case i > cur:
			label = lk.c("dim", false, label)
		}
		parts = append(parts, lk.mark(i, cur, m.failStep)+" "+label)
	}
	title := lk.c("accent", true, m.t("title"))
	right := lk.c("dim", false, fmt.Sprintf(m.t("stepof"), min(cur+1, nSteps), nSteps))
	gap := max(w-lipgloss.Width(title)-lipgloss.Width(right), 1)
	return title + strings.Repeat(" ", gap) + right + "\n" + wrap(strings.Join(parts, "   "), w) + "\n"
}

// reasonOf says a failure in the screens' language: why, and what to do. Without a text of its own for the identifier, the installer's.
func (m *model) reasonOf(e *Event) (why, do string) {
	if e == nil {
		return "", ""
	}
	key := e.Reason
	if strings.HasPrefix(key, "repo_4") && key != "repo_403" && key != "repo_429" {
		key = "repo_4xx"
	}
	if tx, ok := reasonText[key]; ok && m.lang == "fr" {
		return tx[0], tx[1]
	}
	if m.lang == "fr" {
		// No text of its own: never the installer's English in the middle of the French; it comes below, as a quotation.
		tx := reasonText["error"]
		return tx[0], tx[1]
	}
	why, do = clean(e.ReasonEN), clean(e.HintEN)
	if why == "" {
		why = clean(e.Reason)
	}
	return why, do
}

// readsLog: the failure is one whose cause only the installer's journal tells (a stop of install.sh, or no known reason): its last
// lines are shown without being asked for.
func readsLog(e *Event) bool {
	switch e.Reason {
	case "installsh_stopped", "installsh_failed", "error", "":
		return true
	}
	_, known := reasonText[e.Reason]
	return !known && !strings.HasPrefix(e.Reason, "repo_4")
}

// noteOf says the installer's note in the screens' language. A note without a text of its own is the installer's, and quoted then.
func (m *model) noteOf(note string) (text string, quoted bool) {
	if m.lang == "fr" {
		for _, n := range noteText {
			if strings.HasPrefix(note, n[0]) {
				return n[1], false
			}
		}
		return clean(note), true
	}
	return clean(note), false
}

// checkView is the check: its verdict first, then the end of what it printed, in the room the window leaves.
func (m *model) checkView(w int) string {
	lk := m.look
	intro := wrap(m.t("check_intro"), w) + "\n\n"
	if !m.chkDone {
		return intro + lk.c("accent", true, m.spin()) + "  " + m.t("checking") + "\n"
	}
	var b strings.Builder
	help := m.t("help_check")
	if m.chkRC == 0 {
		b.WriteString(intro + lk.c("ok", true, wrap(lk.sym("done")+" "+m.t("check_ok"), w)) + "\n")
	} else {
		help = m.t("help_check_ko")
		// With the whole output asked for, the explanations leave it their place.
		if !m.showLog {
			b.WriteString(intro)
		}
		b.WriteString(lk.c("bad", true, wrap(lk.sym("fail")+" "+m.t("check_ko"), w)) + "\n")
		if !m.showLog {
			b.WriteString(m.checkWhy(w))
		}
	}
	tail := "\n" + lk.c("dim", false, wrap(help, w)) + "\n"
	top := strings.Count(m.header(w), "\n") + 1
	room := m.h - 1 - top - strings.Count(b.String(), "\n") - strings.Count(tail, "\n") - 2
	if out := m.window(m.chkOut, w, room); out != "" {
		b.WriteString("\n" + lk.c("dim", false, out) + "\n")
	}
	return b.String() + tail
}

// checkWhy is what a failed check says: why, and what to do.
func (m *model) checkWhy(w int) string {
	lk := m.look
	var f *Event
	for i := range m.chkEv {
		if m.chkEv[i].Ev == "fail" {
			f = &m.chkEv[i]
		}
	}
	if f == nil {
		return ""
	}
	var b strings.Builder
	why, do := m.reasonOf(f)
	b.WriteString("\n" + wrap(fmt.Sprintf(m.t("fail_why"), why), w) + "\n")
	if m.lang == "fr" && f.ReasonEN != "" && clean(f.ReasonEN) != why {
		b.WriteString(lk.c("dim", false, wrap(clean(f.ReasonEN), w)) + "\n")
	}
	if do != "" {
		b.WriteString("\n" + lk.c("text", true, m.t("fail_do_title")) + "\n" + wrap(do, w) + "\n")
	}
	return b.String()
}

// window is n screen lines of a text: all of it when it fits, else its end, moved up by m.chkUp lines, under a line that says which
// part is shown and how to see the rest. Nothing when there is no room for that line and one of the text.
func (m *model) window(s string, w, n int) string {
	s = strings.TrimRight(s, "\n")
	if s == "" {
		return ""
	}
	lines := strings.Split(wrap(s, w), "\n")
	if len(lines) <= n {
		m.chkUp = 0
		return strings.Join(lines, "\n")
	}
	say := func(from, to int) string { return wrap(m.keys(fmt.Sprintf(m.t("part"), from, to, len(lines))), w) }
	n -= strings.Count(say(len(lines), len(lines)), "\n") + 1
	if n < 1 {
		return ""
	}
	m.chkUp = min(max(m.chkUp, 0), len(lines)-n)
	from := len(lines) - n - m.chkUp
	return say(from+1, from+n) + "\n" + strings.Join(lines[from:from+n], "\n")
}

// tailLines is the last n screen lines of a text, each line wrapped to the width.
func tailLines(s string, w, n int) string {
	var out []string
	for _, l := range strings.Split(strings.TrimRight(s, "\n"), "\n") {
		out = append(out, strings.Split(wrap(l, w), "\n")...)
	}
	if len(out) > n {
		out = out[len(out)-n:]
	}
	return strings.Join(out, "\n")
}

// The steps the list shows, by the installer's identifiers: check and hosts are one preparation.
type group struct {
	key string
	ids []string
}

var groups = []group{{"r_prep", []string{"check", "hosts"}}, {"r_zimbra", []string{"zimbra"}}, {"r_modules", []string{"modules"}}, {"r_configure", []string{"configure"}}, {"r_status", []string{"status"}}}

// The installer's commands, as the driver runs them: its stages, in order. The installer's own steps (check, hosts, zimbra, then
// the configure and status the install command goes through itself, then the later commands) are not the screens' list: the
// "install" command does the whole of a first installation, its last step says "done", and the modules, configure and status
// commands follow it. The driver marks each stage it starts; the list follows the stage.
var stageOrder = []string{"zimbra", "modules", "configure", "status"}

func stageIndex(s string) int {
	for i, x := range stageOrder {
		if x == s {
			return i
		}
	}
	return -1
}

// stateOf is a group's state: fail, start, ok or "" (not started). Group 0 is the preparation (check and hosts, which the install
// command does first); the others are the stages.
func (m *model) stateOf(i int) string {
	st := map[string]string{}
	for _, s := range m.prog.Steps {
		st[s.ID] = s.State
	}
	cur := stageIndex(m.stage)
	failed := m.ended && m.endRC != 0 && m.prog.Failed != nil
	inPrep := failed && (m.prog.Failed.Step == "check" || m.prog.Failed.Step == "hosts")
	if m.ended && m.endRC == 0 && m.prog.Done != nil {
		return "ok"
	}
	if i == 0 {
		switch {
		case inPrep:
			return "fail"
		case cur < 0:
			return ""
		case cur > 0 || st["zimbra"] != "":
			return "ok"
		}
		return "start"
	}
	switch {
	case cur < 0 || inPrep:
		return ""
	case i-1 < cur:
		return "ok"
	case i-1 == cur:
		switch {
		case failed:
			return "fail"
		case cur == 0 && st["zimbra"] == "":
			return "" // the preparation is still at work
		}
		return "start"
	}
	return ""
}

// progress is the fraction of the whole: the stages done at their weight, the one under way by its time, never all of it.
func (m *model) progress() float64 {
	w := map[string]float64{
		// The install command goes through configure and status itself, before the modules: its stage holds their weight too.
		"zimbra":    m.weights["check"] + m.weights["hosts"] + m.weights["zimbra"] + m.weights["configure"] + m.weights["status"],
		"modules":   m.weights["modules"],
		"configure": m.weights["configure"],
		"status":    m.weights["status"],
	}
	total, done := 0.0, 0.0
	cur := stageIndex(m.stage)
	for i, s := range stageOrder {
		total += w[s]
		switch {
		case m.ended && m.endRC == 0 && m.prog.Done != nil, i < cur:
			done += w[s]
		case i == cur && w[s] > 0 && !m.stageSince.IsZero():
			done += w[s] * min(0.95, time.Since(m.stageSince).Seconds()/w[s])
		}
	}
	if total == 0 {
		return 0
	}
	return min(done/total, 1)
}

func (m *model) bar(frac float64, w int) string {
	lk := m.look
	n := max(int(frac*float64(w-8)), 0)
	return lk.c("accent", false, strings.Repeat(lk.sym("full"), n)) + lk.c("dim", false, strings.Repeat(lk.sym("empty"), w-8-n)) +
		fmt.Sprintf(" %3d%%", int(frac*100))
}

func clock(d time.Duration) string {
	s := int(d.Seconds())
	return fmt.Sprintf("%02d:%02d", s/60, s%60)
}

func (m *model) elapsed() time.Duration {
	t0 := m.startedAt
	if t0.IsZero() {
		t0 = m.tstart
	}
	end := m.finish
	if end.IsZero() {
		end = time.Now()
	}
	return end.Sub(t0)
}

// logLines is the end of the installer's own output, read from the run log.
func (m *model) logLines(w, n int) string {
	f, err := os.Open(m.paths.Log())
	if err != nil {
		return ""
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return ""
	}
	size := int64(8192)
	if st.Size() < size {
		size = st.Size()
	}
	buf := make([]byte, size)
	if _, err := f.ReadAt(buf, st.Size()-size); err != nil && size > 0 {
		return ""
	}
	return tailLines(clean(string(buf)), w, n)
}

func (m *model) runView(w int) string {
	lk := m.look
	var b strings.Builder
	note := m.t("run_note")
	if m.mode == mFollow {
		note = m.t("run_follow")
	}
	b.WriteString(lk.c("dim", false, wrap(note, w)) + "\n\n")
	for i, g := range groups {
		label := m.t(g.key)
		switch m.stateOf(i) {
		case "ok":
			b.WriteString("  " + lk.c("ok", false, lk.sym("done")) + "  " + label + "\n")
		case "start":
			b.WriteString("  " + lk.c("accent", true, m.spin()) + "  " + lk.c("text", true, label) + "\n")
			if m.prog.Note != "" {
				text, quoted := m.noteOf(m.prog.Note)
				kind := "warn"
				if quoted {
					kind = "dim"
				}
				b.WriteString(lk.c(kind, false, lipgloss.NewStyle().Width(w).PaddingLeft(5).Render(text)) + "\n")
			}
		case "fail":
			b.WriteString("  " + lk.c("bad", true, lk.sym("fail")) + "  " + lk.c("bad", true, label) + "\n")
		default:
			b.WriteString("  " + lk.c("dim", false, lk.sym("todo")) + "  " + lk.c("dim", false, label) + "\n")
		}
	}
	b.WriteString("\n" + m.bar(m.progress(), w) + "\n")
	b.WriteString(fmt.Sprintf("%s %s\n", lk.c("dim", false, m.t("elapsed")), clock(m.elapsed())))
	tail := "\n" + lk.c("dim", false, wrap(m.t("help_run"), w)) + "\n"
	if m.showLog {
		room := m.h - 3 - strings.Count(b.String(), "\n") - strings.Count(tail, "\n") - 2
		if room >= 2 {
			b.WriteString("\n" + lk.c("dim", true, m.t("log_title")) + "\n" + lk.c("dim", false, m.logLines(w, room)) + "\n")
		}
	}
	b.WriteString(tail)
	return b.String()
}

func (m *model) endView(w int) string {
	lk := m.look
	var b strings.Builder
	if f := m.prog.Failed; f != nil {
		why, do := m.reasonOf(f)
		b.WriteString(lk.c("bad", true, lk.sym("fail")+" "+m.t("fail_title")) + "\n\n")
		b.WriteString(wrap(fmt.Sprintf(m.t("fail_why"), why), w) + "\n")
		if m.lang == "fr" && f.ReasonEN != "" && f.ReasonEN != why {
			b.WriteString(lk.c("dim", false, wrap(clean(f.ReasonEN), w)) + "\n")
		}
		b.WriteString("\n" + lk.c("text", true, m.t("fail_do_title")) + "\n")
		switch {
		case do != "":
			b.WriteString(wrap(do, w) + "\n")
		case f.Resume:
			b.WriteString(wrap(m.t("fail_resume"), w) + "\n")
		default:
			b.WriteString(wrap(m.t("fail_noresume"), w) + "\n")
		}
		if m.showLog || readsLog(f) {
			d := clean(f.Detail)
			if d == "" {
				d = m.logLines(w, 12)
			}
			b.WriteString("\n" + lk.c("dim", true, m.t("log_title")) + "\n" + lk.c("dim", false, tailLines(d, w, max(3, m.h-24))) + "\n")
		}
		if f.Log != "" {
			b.WriteString("\n" + lk.c("dim", false, wrap(fmt.Sprintf(m.t("fail_log"), clean(f.Log)), w)) + "\n")
		}
		help := m.t("help_fail_noresume")
		if f.Resume && m.mode != mFollow {
			help = m.t("help_fail")
		}
		b.WriteString("\n" + lk.c("dim", false, help) + "\n")
		return b.String()
	}
	d := m.prog.Done
	b.WriteString(lk.c("ok", true, lk.sym("done")+" "+m.t("done_title")) + "\n\n")
	web, con := clean(d.URLs.Webmail), clean(d.URLs.Console)
	lines := m.t("done_web") + m.colon() + lk.c("accent", false, web)
	if con != "" {
		lines += "\n" + m.t("done_con") + m.colon() + lk.c("accent", false, con)
	}
	b.WriteString(lines + "\n\n")
	pf := clean(d.Password)
	if pf == "" {
		pf = "/root/fluid-ng-installer/admin-password"
	}
	if acc := m.adminAccount(); acc != "" {
		b.WriteString(m.t("done_account") + m.colon() + lk.c("accent", false, acc) + "\n")
	}
	b.WriteString(wrap(fmt.Sprintf(m.t("done_pw"), pf), w) + "\n\n")
	b.WriteString(wrap(m.t("done_next"), w) + "\n\n")
	if d.OldConsoleClosed {
		b.WriteString(lk.c("warn", false, wrap(m.t("done_7071"), w)) + "\n\n")
	}
	b.WriteString(lk.c("dim", false, fmt.Sprintf(m.t("done_time"), clock(m.elapsed()))+"   "+m.t("help_done")) + "\n")
	return b.String()
}

// adminAccount is the administrator's address: ADMIN of the answers file as it stands when it names one, else admin@ the domain.
func (m *model) adminAccount() string {
	if d := m.prog.Done; d != nil && clean(d.Admin) != "" {
		return clean(d.Admin) // the installer says it
	}
	b, _ := os.ReadFile(m.answers)
	if a := clean(getKey(b, "ADMIN")); a != "" {
		return a // the installer takes ADMIN as it is
	}
	d := strings.TrimSpace(m.domain)
	if d == "" {
		d = clean(getKey(b, "DOMAIN"))
	}
	if d == "" {
		return ""
	}
	return "admin@" + d
}
