package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

// The screens do not own the installation. A driver, started apart (detached, with no terminal), runs the installer's commands one
// after the other; the screens only read the events it and the installer write. A connection that drops, or a window that closes,
// leaves the installation going, and the screens that start again find it by its lock and follow it.

// The lock of the screens (screens.lock) says that a driver is at work. It is taken by the screens that start the installation, before
// anything is written, and handed to the driver, so that two screens cannot both start one. A driver killed hard (SIGKILL, the
// kernel's OOM) lets go of it while the installer it started may still run: the installer's own lock ($STATE/verrou, flock -E 75)
// then refuses a second pass, and the screens say the installation stopped.

// Paths are the places the screens and the driver agree on, all under one directory only root writes.
type Paths struct {
	State     string // /root/fluid-ng-installer
	Installer string // the installer's path
}

func (p Paths) Events() string         { return filepath.Join(p.State, "events.jsonl") }
func (p Paths) Log() string            { return filepath.Join(p.State, "screens.log") }
func (p Paths) Lock() string           { return filepath.Join(p.State, "screens.lock") }
func (p Paths) AnswersInstall() string { return filepath.Join(p.State, "answers-install") }

// ErrBusy says that an installation is at work: the lock is held.
var ErrBusy = errors.New("an installation is running")

// Acquire takes the lock of the screens, for the installation they are about to start. Nothing else may be written before it is held.
func (p Paths) Acquire() (*os.File, error) {
	if err := os.MkdirAll(p.State, 0o700); err != nil {
		return nil, err
	}
	f, err := os.OpenFile(p.Lock(), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		f.Close()
		if errors.Is(err, syscall.EWOULDBLOCK) {
			return nil, ErrBusy
		}
		return nil, err
	}
	return f, nil
}

// InstallerRunning says whether the installer itself is at work, started by another way (by hand, by the Ansible role): its own lock is held.
func (p Paths) InstallerRunning() bool {
	// The state directory has had two names: the installer reads the lock of either (zcs-ng-installer is the former one).
	for _, d := range []string{p.State, filepath.Join(filepath.Dir(p.State), "zcs-ng-installer")} {
		f, err := os.OpenFile(filepath.Join(d, "verrou"), os.O_RDONLY, 0)
		if err != nil {
			continue
		}
		err = syscall.Flock(int(f.Fd()), syscall.LOCK_SH|syscall.LOCK_NB)
		if err == nil {
			_ = syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
		}
		f.Close()
		if errors.Is(err, syscall.EWOULDBLOCK) {
			return true
		}
	}
	return false
}

// Locked says whether a driver holds the lock: an installation is going on.
func (p Paths) Locked() bool {
	f, err := os.OpenFile(p.Lock(), os.O_RDONLY, 0)
	if err != nil {
		return false
	}
	defer f.Close()
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		return errors.Is(err, syscall.EWOULDBLOCK)
	}
	_ = syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
	return false
}

// Job is what the driver does: the answers the installer reads, and what to run.
type Job struct {
	Answers     string   // the answers file, the reference
	Pkgs        []string // the packages of the modules, for the installer's apt step
	SkipInstall bool     // Zimbra is there already
}

// Stage is one command of the installer.
type Stage struct {
	Step string // the step it carries, for a failure the installer did not describe
	Args []string
}

// Stages are the installer's commands for a job, in order: the route of the Ansible role, as the script's own screens went.
func (p Paths) Stages(j Job) []Stage {
	var s []Stage
	if !j.SkipInstall {
		s = append(s, Stage{"zimbra", []string{"install", p.AnswersInstall()}})
	}
	if len(j.Pkgs) > 0 {
		s = append(s, Stage{"modules", append([]string{"apt-modules", j.Answers}, j.Pkgs...)})
	}
	s = append(s, Stage{"configure", []string{"configure", j.Answers}}, Stage{"status", []string{"status", j.Answers}})
	return s
}

// childEnv is the environment of a command of the installer: the events file, and nothing of the terminal.
func (p Paths) childEnv() []string {
	env := os.Environ()
	out := env[:0:0]
	for _, e := range env {
		if strings.HasPrefix(e, "FLUIDNG_INSTALLER_EVENTS=") {
			continue
		}
		out = append(out, e)
	}
	return append(out, "FLUIDNG_INSTALLER_EVENTS="+p.Events(), "TERM=dumb")
}

// StartDriver starts the driver, apart from the terminal: it survives the screens and the connection. lock is the lock Acquire took: the
// driver keeps it for the whole installation, and the screens let go of their copy once it runs.
func (p Paths) StartDriver(self string, j Job, lock *os.File) error {
	if err := os.MkdirAll(p.State, 0o700); err != nil {
		return err
	}
	// A new run, a new file of events: the installer refuses a file that is not root's or has a mode over 600.
	if err := os.WriteFile(p.Events(), nil, 0o600); err != nil {
		return err
	}
	args := []string{"drive", "--lock-fd", "3", "--state", p.State, "--installer", p.Installer, "--answers", j.Answers}
	if j.SkipInstall {
		args = append(args, "--skip-install")
	}
	args = append(args, j.Pkgs...)
	log, err := os.OpenFile(p.Log(), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return err
	}
	defer log.Close()
	cmd := exec.Command(self, args...)
	cmd.Stdin, cmd.Stdout, cmd.Stderr = nil, log, log
	cmd.ExtraFiles = []*os.File{lock}
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		return err
	}
	return cmd.Process.Release()
}

// Drive runs the stages, holding the lock, and writes what the installer did not say itself: a failure without a reason, and the end.
func (p Paths) Drive(j Job, held *os.File) int {
	lf := held
	if lf == nil {
		var err error
		if lf, err = p.Acquire(); err != nil {
			fmt.Fprintln(os.Stderr, "the lock is not taken:", err)
			return 75
		}
	}
	defer lf.Close()
	rc := 0
	for _, st := range p.Stages(j) {
		p.emit(map[string]any{"v": 1, "ev": "driver", "state": "stage", "stage": st.Step})
		c := exec.Command(p.Installer, st.Args...)
		c.Env = p.childEnv()
		c.Stdin = nil
		lg, lerr := os.OpenFile(p.Log(), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
		if lerr == nil {
			c.Stdout, c.Stderr = lg, lg
		}
		err := c.Run()
		if lg != nil {
			lg.Close()
		}
		if err == nil {
			continue
		}
		rc = 1
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			rc = ee.ExitCode()
		}
		// The installer says why when it knows. When it stopped without saying (killed, no event), the driver says it.
		if !p.failedAlready() {
			p.emit(map[string]any{"v": 1, "ev": "fail", "step": st.Step, "reason": "error", "reason_en": fmt.Sprintf("%s stopped with code %d", st.Args[0], rc), "resume": true, "log": p.Log()})
		}
		break
	}
	p.emit(map[string]any{"v": 1, "ev": "driver", "state": "end", "rc": rc})
	return rc
}

// failedAlready says whether the events file holds a failure: only a "done" takes one back.
func (p Paths) failedAlready() bool {
	t := &Tail{Path: p.Events()}
	evs, _ := t.Read()
	var pg Progress
	for _, e := range evs {
		pg.Apply(e)
	}
	return pg.Failed != nil
}

// emit appends one line to the events file, in one write.
func (p Paths) emit(m map[string]any) {
	m["t"] = time.Now().UTC().Format(time.RFC3339)
	b, err := marshalLine(m)
	if err != nil {
		return
	}
	f, err := os.OpenFile(p.Events(), os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o600)
	if err != nil {
		return
	}
	defer f.Close()
	_, _ = f.Write(b)
}

// Capture runs a command of the installer that answers at once (check, hosts-plan, plan) and gives its output and its code, with the
// events it wrote, in a file of its own that is removed afterwards.
func (p Paths) Capture(args ...string) (out string, rc int, evs []Event, err error) {
	if err = os.MkdirAll(p.State, 0o700); err != nil {
		return
	}
	ef, err := os.CreateTemp(p.State, "events-capture-*.jsonl")
	if err != nil {
		return
	}
	ef.Close()
	defer os.Remove(ef.Name())
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Minute)
	defer cancel()
	c := exec.CommandContext(ctx, p.Installer, args...)
	c.Env = append(removeEnv(os.Environ(), "FLUIDNG_INSTALLER_EVENTS"), "FLUIDNG_INSTALLER_EVENTS="+ef.Name(), "TERM=dumb")
	// A grandchild that keeps the output open must not hold Wait past the delay.
	c.WaitDelay = 5 * time.Second
	var buf strings.Builder
	c.Stdout, c.Stderr = &buf, &buf
	werr := c.Run()
	var ee *exec.ExitError
	switch {
	case ctx.Err() != nil:
		err = errors.New("timeout")
	case errors.As(werr, &ee):
		rc = ee.ExitCode()
	case werr != nil:
		err = werr
	}
	out = buf.String()
	t := &Tail{Path: ef.Name()}
	evs, _ = t.Read()
	return
}

func removeEnv(env []string, name string) []string {
	var out []string
	for _, e := range env {
		if !strings.HasPrefix(e, name+"=") {
			out = append(out, e)
		}
	}
	return out
}
