package main

import (
	"strings"

	"charm.land/bubbles/v2/key"
	"charm.land/huh/v2"
	"charm.land/lipgloss/v2"
)

// look is how the screens are drawn: with colour and symbols, or in the plain fallback.
type look struct {
	color, uni, dark bool
}

// The palette is the console's.
var pal = map[bool]map[string]string{
	true:  {"text": "#EDEDF1", "dim": "#9696A2", "accent": "#5ED3C3", "ok": "#4ADE80", "warn": "#FBBF24", "bad": "#F87171", "line": "#2A2A32", "onaccent": "#0B0B0F"},
	false: {"text": "#16161B", "dim": "#686874", "accent": "#0E7A70", "ok": "#15803D", "warn": "#B45309", "bad": "#B42318", "line": "#C9C9D2", "onaccent": "#FFFFFF"},
}

// c paints s in the colour kind says; bold when asked. Nothing in the fallback.
func (l look) c(kind string, bold bool, s string) string {
	if !l.color {
		return s
	}
	st := lipgloss.NewStyle().Foreground(lipgloss.Color(pal[l.dark][kind]))
	if bold {
		st = st.Bold(true)
	}
	return st.Render(s)
}

func (l look) sym(k string) string {
	u := map[string]string{"done": "✓", "cur": "●", "todo": "○", "fail": "✗", "full": "█", "empty": "░", "rule": "─", "dot": "·"}
	a := map[string]string{"done": "[x]", "cur": "[>]", "todo": "[ ]", "fail": "[!]", "full": "#", "empty": ".", "rule": "-", "dot": "-"}
	if l.uni {
		return u[k]
	}
	return a[k]
}

func (l look) spin(frame int) string {
	if l.uni {
		f := []string{"⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"}
		return f[frame%len(f)]
	}
	f := []string{"-", "\\", "|", "/"}
	return "[" + f[frame%len(f)] + "]"
}

// mark is the sign of a step in the list at the top: done, current, still to do, or the one that failed (red, at the top).
func (l look) mark(i, cur, fail int) string {
	switch {
	case i == fail:
		return l.c("bad", true, l.sym("fail"))
	case i < cur:
		return l.c("ok", false, l.sym("done"))
	case i == cur:
		return l.c("accent", true, l.sym("cur"))
	}
	return l.c("dim", false, l.sym("todo"))
}

// keymap says the keys in our words.
func (m *model) keymap() *huh.KeyMap {
	km := huh.NewDefaultKeyMap()
	b := func(keys, help, desc string) key.Binding {
		return key.NewBinding(key.WithKeys(strings.Split(keys, ",")...), key.WithHelp(help, desc))
	}
	off := func() key.Binding { return key.NewBinding(key.WithDisabled()) }
	km.Quit = b("esc", "esc", m.t("k_back"))
	km.Input.Next, km.Input.Submit, km.Input.Prev = b("enter,tab", "enter", m.t("k_next")), b("enter", "enter", m.t("k_next")), b("shift+tab", "shift+tab", m.t("k_prev"))
	km.Select.Next, km.Select.Submit, km.Select.Prev = b("enter,tab", "enter", m.t("k_next")), b("enter", "enter", m.t("k_next")), b("shift+tab", "shift+tab", m.t("k_prev"))
	km.MultiSelect.Next, km.MultiSelect.Submit, km.MultiSelect.Prev = b("enter,tab", "enter", m.t("k_next")), b("enter", "enter", m.t("k_next")), b("shift+tab", "shift+tab", m.t("k_prev"))
	km.MultiSelect.Toggle = b("space,x", "space", m.t("k_toggle"))
	km.MultiSelect.Up, km.MultiSelect.Down = b("up,k", "up/down", m.t("k_move")), key.NewBinding(key.WithKeys("down", "j"), key.WithHelp("", ""))
	km.Select.Up, km.Select.Down = b("up,k", "up/down", m.t("k_move")), key.NewBinding(key.WithKeys("down", "j"), key.WithHelp("", ""))
	km.MultiSelect.Filter, km.MultiSelect.SetFilter, km.MultiSelect.ClearFilter = off(), off(), off()
	km.MultiSelect.SelectAll, km.MultiSelect.SelectNone = off(), off()
	km.MultiSelect.GotoTop, km.MultiSelect.GotoBottom, km.MultiSelect.HalfPageUp, km.MultiSelect.HalfPageDown = off(), off(), off(), off()
	km.Confirm.Next, km.Confirm.Submit, km.Confirm.Prev = b("enter", "enter", m.t("k_next")), b("enter", "enter", m.t("k_next")), b("shift+tab", "shift+tab", m.t("k_prev"))
	km.Confirm.Toggle = b("left,right,h,l", "left/right", m.t("k_toggle2"))
	km.Confirm.Accept, km.Confirm.Reject = b("y,o", "y", m.t("install")), b("n", "n", m.t("back"))
	return km
}

// theme is the console's palette and symbols, or the plain fallback. The modules are real boxes to tick ([x] and [ ]), and the choice of
// the summary is two buttons: the one that holds the choice is filled (in the fallback, between brackets).
func (m *model) theme() huh.Theme {
	return huh.ThemeFunc(func(bool) *huh.Styles {
		t := huh.ThemeBase(m.look.dark)
		lk := m.look
		col := func(k string) lipgloss.Style {
			if !lk.color {
				return lipgloss.NewStyle()
			}
			return lipgloss.NewStyle().Foreground(lipgloss.Color(pal[lk.dark][k]))
		}
		barChar, sel := "|", "> "
		if lk.uni {
			barChar, sel = "┃", "❯ "
		}
		t.Focused.Base = col("accent").PaddingLeft(1).Border(lipgloss.Border{Left: barChar}, false, false, false, true)
		t.Blurred.Base = lipgloss.NewStyle().PaddingLeft(1).Border(lipgloss.HiddenBorder(), false, false, false, true)
		for _, f := range []*huh.FieldStyles{&t.Focused, &t.Blurred} {
			f.Title = col("text").Bold(lk.color)
			f.Description = col("dim")
			f.ErrorIndicator = col("bad").SetString(" *")
			f.ErrorMessage = col("bad")
			f.SelectSelector = col("accent").SetString(sel)
			f.MultiSelectSelector = col("accent").SetString(sel)
			f.SelectedPrefix = col("accent").SetString("[x] ")
			f.UnselectedPrefix = col("dim").SetString("[ ] ")
			f.SelectedOption = col("text")
			f.UnselectedOption = col("text")
			f.NextIndicator = lipgloss.NewStyle().SetString(" ...")
			f.PrevIndicator = lipgloss.NewStyle().SetString("... ")
			f.TextInput.Text = col("text")
			f.TextInput.Prompt = col("accent")
			f.TextInput.Placeholder = col("dim")
			f.NoteTitle = col("accent").Bold(lk.color)
			if lk.color {
				f.FocusedButton = lipgloss.NewStyle().Background(lipgloss.Color(pal[lk.dark]["accent"])).Foreground(lipgloss.Color(pal[lk.dark]["onaccent"])).Bold(true).Padding(0, 2).MarginRight(1)
				f.BlurredButton = lipgloss.NewStyle().Foreground(lipgloss.Color(pal[lk.dark]["dim"])).Background(lipgloss.Color(pal[lk.dark]["line"])).Padding(0, 2).MarginRight(1)
			} else {
				f.FocusedButton = lipgloss.NewStyle().Padding(0, 1).MarginRight(1).Border(lipgloss.Border{Left: "[", Right: "]"}, false, true, false, true)
				f.BlurredButton = lipgloss.NewStyle().Padding(0, 1).MarginRight(1).Border(lipgloss.Border{Left: " ", Right: " "}, false, true, false, true)
			}
		}
		return t
	})
}
