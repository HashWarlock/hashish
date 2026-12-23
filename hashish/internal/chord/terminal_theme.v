module chord

// Port of packages/chord/src/tui/theme.ts and surfaces/active-theme.ts.
// See docs/vroom/PI-LICENSE. All delivery belongs to one owner's event loop.
@[heap; noinit]
pub struct TerminalTheme {
mut:
	current   Theme
	depth     ColorDepth
	serial    i64
	listeners map[i64]fn ()
}

pub fn terminal_theme(theme Theme, depth ColorDepth) &TerminalTheme {
	return &TerminalTheme{
		current: theme
		depth:   depth
	}
}

pub fn (t &TerminalTheme) theme() Theme {
	return t.current
}

// Styling preserves the input. Untrusted text needs sanitization before
// styling, then per-frame filtering before display.
pub fn (t &TerminalTheme) fg(role string, text string) string {
	return '\x1b[' + terminal_color(t.current, role, t.depth, .fg) + 'm' + text + '\x1b[39m'
}

pub fn (t &TerminalTheme) bg(role string, text string) string {
	return '\x1b[' + terminal_color(t.current, role, t.depth, .bg) + 'm' + text + '\x1b[49m'
}

pub fn (mut t TerminalTheme) on_change(listener fn ()) !i64 {
	if t.serial == binary_max_integer || t.listeners.len >= max_bridge_subscriptions {
		return error('Too many terminal theme subscriptions')
	}
	t.serial++
	t.listeners[t.serial] = listener
	return t.serial
}

pub fn (mut t TerminalTheme) remove(token i64) {
	t.listeners.delete(token)
}

// Always notify, even when the theme has the same ID. A listener removed
// during notification is skipped. New listeners start on the next set.
pub fn (mut t TerminalTheme) set(theme Theme) {
	t.current = theme
	for id in t.listeners.keys() {
		if notify := t.listeners[id] { notify() }
	}
}

// The owner delivers registry values in plugin order, followed by zero or
// more picks. The first pick may arrive later than a mode/registry change.
@[heap; noinit]
pub struct ThemeFollower {
mut:
	mode       ThemeMode
	registry   []Theme
	pick       ThemePick
	registered bool
	received   bool
	changed    ?fn (Theme)
}

pub fn follow_active_theme(mode ThemeMode, changed fn (Theme)) &ThemeFollower {
	mut result := &ThemeFollower{
		mode:    mode
		changed: changed
	}
	result.update()
	return result
}

fn (f &ThemeFollower) update() {
	if notify := f.changed {
		notify(active_theme(f.registry, f.pick, f.mode))
	}
}

pub fn (mut f ThemeFollower) set_registry(themes []Theme) {
	if f.changed == none { return }
	f.registry = themes.clone()
	f.registered = true
	f.update()
}

pub fn (mut f ThemeFollower) set_mode(mode ThemeMode) {
	if f.changed == none { return }
	f.mode = mode
	f.update()
}

pub fn (mut f ThemeFollower) set_pick(pick ThemePick) ! {
	if f.changed == none { return }
	if !f.registered { return error('Waiting for the theme registry') }
	if !valid_theme_pick(pick) { return error('Invalid theme choice') }
	// In one unchanged registry and mode, both selections with the
	// same ID are the same first contribution, even with duplicates.
	skip := !f.received && active_theme(f.registry, f.pick, f.mode).id == active_theme(f.registry, pick, f.mode).id
	f.pick = pick
	f.received = true
	if !skip { f.update() }
}

pub fn (mut f ThemeFollower) stop() {
	f.changed = none
	f.registry = []
	f.pick = ThemePick{}
}
