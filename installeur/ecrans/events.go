package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"os"
	"time"
)

// Event is one line of the installer script's machine-readable output (FLUIDNG_INSTALLER_EVENTS): JSON Lines, one object per
// line. The program reads what it knows and ignores the rest: an event or a field it does not know is not an error, and the script
// never removes an identifier it has documented.
type Event struct {
	RC     int       `json:"rc"`
	Stage  string    `json:"stage"` // for the driver's own events: the command it starts
	V      int       `json:"v"`
	T      time.Time `json:"t"`
	Ev     string    `json:"ev"`   // step, note, done, fail
	Step   string    `json:"step"` // a stable identifier: check, hosts, repo, zimbra, modules, configure, status…
	State  string    `json:"state"`
	N      int       `json:"n"`
	Of     int       `json:"of"`
	Reason string    `json:"reason"` // a stable code, for fail
	// The script's own words, in English: what the screens say when they have no text of their own for the identifier.
	ReasonEN string `json:"reason_en"`
	HintEN   string `json:"hint_en"`
	LabelEN  string `json:"label_en"`
	Detail   string `json:"detail"`
	Resume   bool   `json:"resume"`
	Log      string `json:"log"`
	URLs     struct {
		Webmail string `json:"webmail"`
		Console string `json:"console"`
	} `json:"urls"`
	OldConsoleClosed bool   `json:"old_console_closed"`
	Password         string `json:"password_file"`
	Admin            string `json:"admin"` // the administrator's full address, as the installer creates it
	Note             string `json:"note"`
}

// ParseEvent reads one line. A line that is not a JSON object is an error the caller may skip.
func ParseEvent(line []byte) (Event, error) {
	line = bytes.TrimSpace(line)
	var e Event
	if len(line) == 0 || line[0] != '{' {
		return e, errors.New("not an event")
	}
	if err := json.Unmarshal(line, &e); err != nil { // unknown fields are ignored by encoding/json
		return Event{}, err
	}
	if e.Ev == "" {
		return Event{}, errors.New("event without a kind")
	}
	return e, nil
}

// Tail reads the events a file has gained since the last call. A last line that is not ended yet is left for the next call.
type Tail struct {
	Path string
	off  int64
	Bad  int // lines that were not events
}

func (t *Tail) Read() ([]Event, error) {
	f, err := os.Open(t.Path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	// A file emptied (a new run) is read from its start again.
	if st, err := f.Stat(); err == nil && st.Size() < t.off {
		t.off = 0
	}
	if _, err := f.Seek(t.off, io.SeekStart); err != nil {
		return nil, err
	}
	b, err := io.ReadAll(io.LimitReader(f, 4<<20))
	if err != nil {
		return nil, err
	}
	// A line longer than what is read at once is skipped, not waited for.
	if len(b) == 4<<20 && bytes.IndexByte(b, '\n') < 0 {
		t.off += int64(len(b))
		t.Bad++
		return nil, nil
	}
	var out []Event
	for {
		i := bytes.IndexByte(b, '\n')
		if i < 0 {
			break
		}
		line := b[:i]
		b = b[i+1:]
		t.off += int64(i + 1)
		if e, err := ParseEvent(line); err == nil {
			out = append(out, e)
		} else if len(bytes.TrimSpace(line)) > 0 {
			t.Bad++
		}
	}
	return out, nil
}

// StepState is what the screens show of a step.
type StepState struct {
	ID    string
	State string // "", start, ok, skip, fail
	Label string // the script's English label, when it gave one
	N, Of int
}

// Progress folds the events into the list of the steps, in the order they were first seen, the failure if there is one, and the end.
type Progress struct {
	Steps  []StepState
	Failed *Event
	Done   *Event
	Note   string // the last note, until a step or a stage says that the installer has moved on
}

// Plan sets the steps before any event, from the script's plan.
func (p *Progress) Plan(ids []string) {
	for _, id := range ids {
		p.step(id)
	}
}

func (p *Progress) step(id string) *StepState {
	for i := range p.Steps {
		if p.Steps[i].ID == id {
			return &p.Steps[i]
		}
	}
	p.Steps = append(p.Steps, StepState{ID: id})
	return &p.Steps[len(p.Steps)-1]
}

// Apply takes one event in.
func (p *Progress) Apply(e Event) {
	switch e.Ev {
	case "driver":
		p.Note = ""
	case "step":
		if e.Step == "" {
			return
		}
		p.Note = ""
		s := p.step(e.Step)
		s.State = e.State
		if e.LabelEN != "" {
			s.Label = e.LabelEN
		}
		if e.Of > 0 {
			s.N, s.Of = e.N, e.Of
		}
		if e.State == "fail" {
			c := e
			p.Failed = &c
		}
	case "fail":
		c := e
		p.Failed = &c
		if e.Step != "" {
			p.step(e.Step).State = "fail"
		}
	case "done":
		c := e
		p.Done = &c
		p.Failed = nil
	case "note":
		if e.Note != "" {
			p.Note = e.Note
		}
	}
}

// Current is the index of the step under way (the first started and not ended, else the first not started), or -1.
func (p *Progress) Current() int {
	for i, s := range p.Steps {
		if s.State == "start" || s.State == "fail" {
			return i
		}
	}
	for i, s := range p.Steps {
		if s.State == "" {
			return i
		}
	}
	return -1
}

func marshalLine(m map[string]any) ([]byte, error) {
	b, err := json.Marshal(m)
	if err != nil {
		return nil, err
	}
	return append(b, '\n'), nil
}
