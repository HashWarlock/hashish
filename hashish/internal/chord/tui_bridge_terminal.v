module chord

// Port of packages/chord/src/tui/terminal.ts (MIT, docs/vroom/PI-LICENSE).
// Each wrapper starts with the launch metadata. Its internal resize listener
// runs before subscriptions made through that wrapper.
@[noinit]
pub struct BridgeTerminal {
mut:
	channel    &SandboxChannel
	columns    i64
	rows       i64
	size_token i64
}

pub fn bridge_terminal(mut channel SandboxChannel) !&BridgeTerminal {
	mut t := &BridgeTerminal{
		channel: channel
		columns: channel.start.columns
		rows:    channel.start.rows
	}
	t.size_token = channel.on_resize(fn [mut t] (columns i64, rows i64) {
		t.columns = columns
		t.rows = rows
	})!
	return t
}

pub fn (t &BridgeTerminal) columns() i64 {
	return t.columns
}

pub fn (t &BridgeTerminal) rows() i64 {
	return t.rows
}

pub fn (t &BridgeTerminal) write(data string) ! {
	t.channel.write(data)!
}

pub fn (mut t BridgeTerminal) on_input(listener fn (string)) !i64 {
	return t.channel.on_input(listener)
}

pub fn (mut t BridgeTerminal) on_resize(listener fn ()) !i64 {
	return t.channel.on_resize(fn [listener] (_ i64, _ i64) {
		listener()
	})
}

pub fn (mut t BridgeTerminal) remove(token i64) {
	if token != t.size_token { t.channel.remove(token) }
}
