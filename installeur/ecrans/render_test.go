package main

import (
	"fmt"
	"os"
	"regexp"
	"strings"
	"testing"
	"time"

	"charm.land/lipgloss/v2"
)

// longCheck is a check's output of n lines, long ones among them, the verdict of the script last.
func longCheck(n int) string {
	var b strings.Builder
	for i := 1; i < n; i++ {
		fmt.Fprintf(&b, "line %d:%s\n", i, strings.Repeat(" a word", 4*(i%5)))
	}
	return b.String() + "checks: ok\n"
}

func checked(lang string, w, h, rc, lines int) *model {
	m := &model{L: texts[lang], lang: lang, w: w, h: h, step: stCheck, chkDone: true, chkRC: rc, chkOut: longCheck(lines),
		failStep: -1, look: look{uni: true}}
	if rc != 0 {
		m.chkEv = []Event{{Ev: "fail", Reason: "archive", ReasonEN: strings.Repeat("the archive is not right ", 8), HintEN: "Extract it again."}}
	}
	return m
}

// fits fails when a screen is higher or wider than the window.
func fits(t *testing.T, m *model, what string) string {
	t.Helper()
	s := m.render()
	if n := strings.Count(s, "\n") + 1; n > m.h {
		t.Errorf("%s: %d lines in a window of %d\n%s", what, n, m.h, s)
	}
	for _, l := range strings.Split(s, "\n") {
		if lipgloss.Width(l) > m.w {
			t.Errorf("%s: a line of %d columns in a window of %d: %q", what, lipgloss.Width(l), m.w, l)
		}
	}
	return s
}

func TestCheckShowsItsVerdictAndItsEndInTheWindow(t *testing.T) {
	for _, lang := range []string{"en", "fr"} {
		for _, w := range []int{80, 120} {
			for h := 24; h <= 45; h++ {
				for _, lines := range []int{1, 8, 14, 20, 60} {
					what := fmt.Sprintf("%s %dx%d, %d lines", lang, w, h, lines)
					s := fits(t, checked(lang, w, h, 0, lines), what)
					for _, want := range []string{texts[lang]["check_ok"], "checks: ok", texts[lang]["help_check"]} {
						if !strings.Contains(s, want) {
							t.Errorf("%s: no %q\n%s", what, want, s)
						}
					}
					all := strings.Contains(s, "line 1:") || lines == 1
					if cut := strings.Contains(s, "↑/↓"); cut == all {
						t.Errorf("%s: whole output %v, said to be cut %v\n%s", what, all, cut, s)
					}
					s = fits(t, checked(lang, w, h, 1, lines), what+", failed")
					if !strings.Contains(s, texts[lang]["check_ko"]) || !strings.Contains(s, texts[lang]["fail_do_title"]) {
						t.Errorf("%s: the failure is not said\n%s", what, s)
					}
				}
			}
		}
	}
}

func TestCheckOutputIsReadUpAndDown(t *testing.T) {
	for _, rc := range []int{0, 1} {
		m := checked("en", 80, 24, rc, 60)
		m.showLog = rc != 0 // "l" gives the output the place of the explanations
		m.chkUp = 1000
		s := fits(t, m, "at the top")
		if !strings.Contains(s, "line 1:") || strings.Contains(s, "checks: ok") || !strings.Contains(s, "Lines 1 to ") {
			t.Fatalf("not at the top\n%s", s)
		}
		m.chkUp -= 3
		if s = fits(t, m, "three down"); strings.Contains(s, "line 1:") || !strings.Contains(s, "Lines 4 to ") {
			t.Fatalf("not three lines down\n%s", s)
		}
		m.chkUp = -5
		if s = fits(t, m, "at the end"); !strings.Contains(s, "checks: ok") || m.chkUp != 0 {
			t.Fatalf("not at the end: %d\n%s", m.chkUp, s)
		}
	}
}

func TestLastNoteUnderTheStepUnderWay(t *testing.T) {
	const wait = "Waiting for Ubuntu's automatic updates (unattended-upgrades) to end: nothing to do, the installer goes on by itself"
	for lang, want := range map[string]string{"en": "Waiting for Ubuntu's automatic updates", "fr": "Les mises à jour automatiques d'Ubuntu sont en cours"} {
		m := &model{L: texts[lang], lang: lang, w: 80, h: 24, step: stRun, stage: "modules", stageSince: time.Now(), tstart: time.Now(),
			failStep: -1, look: look{uni: true}, weights: map[string]float64{"modules": 240}}
		m.prog.Apply(Event{Ev: "note", Note: "an earlier one"})
		m.prog.Apply(Event{Ev: "note", Note: wait})
		s := fits(t, m, lang)
		ls := strings.Split(s, "\n")
		at := -1
		for i, l := range ls {
			if strings.Contains(l, texts[lang]["r_modules"]) {
				at = i
			}
		}
		if at < 0 || !strings.Contains(ls[at+1], want) || strings.Contains(s, "an earlier one") {
			t.Fatalf("%s: the note is not under the step\n%s", lang, s)
		}
		if lang == "fr" && strings.Contains(s, "Waiting") {
			t.Fatalf("English in the French screen\n%s", s)
		}
		// The installer moves on: the note goes.
		m.prog.Apply(Event{Ev: "step", Step: "modules", State: "ok"})
		if s = m.render(); strings.Contains(s, want) {
			t.Fatalf("%s: the note stays after the step\n%s", lang, s)
		}
		m.prog.Apply(Event{Ev: "note", Note: "\x1b[31msomething new"})
		if s = m.render(); !strings.Contains(s, "something new") || strings.Contains(s, "\x1b[31m") {
			t.Fatalf("%s: a note without a text of its own\n%q", lang, s)
		}
		m.prog.Apply(Event{Ev: "driver", State: "stage", Stage: "configure"})
		if m.prog.Note != "" {
			t.Fatalf("%s: the note stays after the stage", lang)
		}
	}
}

// Every note the installer of this tree writes has its French text.
func TestInstallersNotesHaveAFrenchText(t *testing.T) {
	b, err := os.ReadFile("../fluid-ng-installer")
	if err != nil {
		t.Skip("the installer is not beside the screens: ", err)
	}
	m := &model{lang: "fr"}
	found := regexp.MustCompile(`\bev note note="([^"]*)"`).FindAllStringSubmatch(string(b), -1)
	t.Logf("%d notes", len(found))
	for _, n := range found {
		if _, quoted := m.noteOf(n[1]); quoted {
			t.Errorf("no French text for %q", n[1])
		}
	}
}
