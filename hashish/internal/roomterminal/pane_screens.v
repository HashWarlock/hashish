module roomterminal

// Pi terminals/pane-screens.ts (MIT, docs/vroom/PI-LICENSE). One
// signed-in pane keeps last-seen times across terminal switches.
// An old subscription cannot publish to a later visit to the same ID.
import hashish.internal.contracts
import rand

pub struct PaneScreen {
pub:
	terminal  string
	title     string
	output_at i64  = -1
	reachable bool = true
}

@[noinit]
pub struct ScreenVisit {
	token string
}

pub struct ScreenList {
pub:
	shown          string
	titles         map[string]string
	unseen         []string
	unavailable    []string
	titles_changed bool
	unseen_changed bool
}

struct ScreenIndex {
mut:
	initialized bool
	activity    TerminalActivity
	sequence    i64
	selected    string
	titles      map[string]string
	unseen      []string
	display     ?TerminalDisplay
}

fn (mut i ScreenIndex) leave() {
	if old := i.display { old.stop() }
	i.display = none
	i.selected = ''
	i.sequence = 0
}

pub fn (p TerminalPane) screen_visit() !ScreenVisit {
	if p.stopped || p.visit == '' { return error(store_refused) }
	return ScreenVisit{p.visit}
}

fn same_terminals(before []string, after []string) bool {
	if before.len != after.len { return false }
	mut found := map[string]bool{}
	for id in before { found[id] = true }
	return after.all(it in found)
}

// Pass an authorized, ordered window list and its screen records as
// one snapshot. Ignore orphan screens while a list is catching up.
// A missing screen says nothing about reachability. Keep ended rows
// until removed. Never retain an unlisted title or last-seen time.
pub fn (mut p TerminalPane) observe_screens(visit ScreenVisit, sequence i64, windows []ToolWindow,
	screens []PaneScreen, now i64) !ScreenList {
	if !contracts.display_accept(!p.stopped && p.visit != '' && visit.token == p.visit, p.index.sequence, sequence, true)
		|| windows.len > 32768 || screens.len > 32768 {
		return error(store_refused)
	}
	mut listed := map[string]bool{}
	for row in windows {
		if !valid_terminal_id(row.terminal) || row.terminal in listed || row.ended < -1 {
			return error(store_refused)
		}
		listed[row.terminal] = true
	}
	mut titles := map[string]string{}
	mut unavailable := []string{}
	mut output := map[string]i64{}
	for screen in screens {
		id := screen.terminal
		if id !in listed { continue }
		if id in output || !safe_label(screen.title, 512) || screen.output_at < -1 || screen.output_at > 9007199254740991 {
			return error(store_refused)
		}
		if screen.title != '' { titles[id] = screen.title }
		if !screen.reachable { unavailable << id }
		output[id] = screen.output_at
	}
	selected := shown_terminal(windows, p.shown) or { '' }
	unseen := p.index.activity.update(windows, output, selected, now)!
	titles_changed := !p.index.initialized || p.index.titles != titles
	unseen_changed := !p.index.initialized || !same_terminals(p.index.unseen, unseen)
	if titles_changed { p.index.titles = titles.move() }
	if unseen_changed { p.index.unseen = unseen.clone() }
	if selected != p.index.selected { p.index.leave() }
	p.index.selected = selected
	p.index.initialized = true
	p.index.sequence = sequence
	return ScreenList{selected, p.index.titles.clone(), p.index.unseen.clone(), unavailable, titles_changed, unseen_changed}
}

// A new feed retires all handles to the old buffer. This is a local
// display of already authorized output. It cannot open a machine or
// grant access. The host retires the pane on account or grant change.
pub fn (mut p TerminalPane) bind_display(visit ScreenVisit, terminal string) !TerminalDisplay {
	if !contracts.display_replace(p.stopped, p.visit != '', p.index.selected != '', visit.token == p.visit,
		terminal == p.index.selected) {
		return error(store_refused)
	}
	if old := p.index.display { old.stop() }
	next := TerminalDisplay{&ScreenBuffer{ stream: rand.uuid_v4() }}
	p.index.display = next
	return next
}
