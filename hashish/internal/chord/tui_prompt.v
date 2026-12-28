module chord

// Trusted prompt control from Pi packages/chord/src/node/tui/launcher.ts
// (MIT, docs/vroom/PI-LICENSE). Decisions only. No terminal or OS handles.
import encoding.utf8
import strings

pub const max_held_units = 1024 * 1024
const max_held_frames = 4096
const prompt_guard_ms = 300
pub const prompt_reset = '\x1b[?2026l\x1b[?1000l\x1b[?1002l\x1b[?1006l\x1b[?1004l\x1b[?2004l\x1b[?25h\x1b7\x1b[r\x1b8\x1b[?7h\x1b[?1049l\x1b[0m'

pub enum PromptEventKind {
	request
	input
	frame
	resize
	linked
	done
	stop
}

// The trusted owner serializes events. Only requests and frames come
// from the client. A linked event is for an already accepted attachment.
pub struct PromptEvent {
pub:
	kind    PromptEventKind
	at_ms   i64
	request BridgeRequest
	data    string
	columns int
	rows    int
	ticket  u64
	windows bool
}

pub enum PromptAction {
	draw
	clear
	write
	input
	resize
	yes
	no
	refused
	exit
}

// A yes describes a single local choice for a single attempt. It is
// never an access grant, success reply, or instruction to invoke the OS.
pub struct PromptIntent {
pub:
	kind    PromptAction
	ticket  u64
	data    string
	columns int
	rows    int
	code    int
}

enum PromptStage {
	idle
	asking
	pending
	stopped
}

pub struct TerminalPrompt {
mut:
	stage       PromptStage
	now_ms      i64
	ready       i64
	ticket      u64
	columns     int = 80
	rows        int = 24
	lines       []string
	held        []string
	held_units  int
	interrupts  []i64
	can_recheck bool
	windows     bool
}

fn (g &TerminalPrompt) resized() PromptIntent {
	return PromptIntent{ kind: .resize, columns: g.columns, rows: g.rows }
}

fn (g &TerminalPrompt) fits(lines []string) bool {
	return g.columns >= 12 && lines.len < g.rows
}

// End synchronized updates, save the cursor and reset the attributes
// explicitly on each line. Only these generated sequences bypass filtering.
fn (g &TerminalPrompt) screen(lines []string, draw bool) PromptIntent {
	top := g.rows - lines.len + 1
	mut buffer := strings.new_builder(128)
	if draw { buffer.write_string('\x1b[?2026l\x1b[s') }
	for i, line in lines {
		buffer.write_string('\x1b[' + (top + i).str() + ';1H')
		if draw {
			buffer.write_string('\x1b[0;30;47m\x1b[2K ' + line + ' ')
		} else {
			buffer.write_string('\x1b[0m\x1b[2K')
		}
	}
	buffer.write_string(if draw { '\x1b[0m' } else { '\x1b[u' })
	return PromptIntent{ kind: if draw { PromptAction.draw } else { PromptAction.clear }, ticket: g.ticket, data: buffer.str() }
}

fn (mut g TerminalPrompt) frame(data string, mut out []PromptIntent) {
	if g.stage != .idle {
		// Count before filtering as Pi does, even for oversize frames.
		// A valid UTF-16 unit accounts for at most three UTF-8 bytes.
		if data.len > 3 * (max_held_units - g.held_units) || !utf8.validate_str(data) { return }
		units := prompt_units(data)
		if units > max_held_units - g.held_units { return }
		g.held_units += units
		if g.held.len == max_held_frames { return }
	}
	clean := filter_output(data) or { return }
	if clean == '' { return }
	if g.stage == .idle {
		out << PromptIntent{ kind: .write, data: clean }
	} else {
		g.held << clean
	}
}

fn (mut g TerminalPrompt) release(mut out []PromptIntent) {
	g.stage = .idle
	g.can_recheck = false
	g.lines = []
	for text in g.held {
		out << PromptIntent{ kind: .write, data: text }
	}
	g.held = []
	g.held_units = 0
	out << g.resized()
}

fn (mut g TerminalPrompt) refuse(mut out []PromptIntent) {
	out << PromptIntent{ kind: .refused, ticket: g.ticket }
	g.release(mut out)
}

fn (mut g TerminalPrompt) ask(lines []string, mut out []PromptIntent) {
	rows := prompt_rows(lines, g.columns)
	if !g.fits(rows) {
		g.refuse(mut out)
		return
	}
	g.lines = lines.clone()
	g.ready = g.now_ms + prompt_guard_ms
	g.stage = .asking
	out << g.screen(rows, true)
}

fn (mut g TerminalPrompt) end(code int, mut out []PromptIntent) {
	// No queued frame can repaint after exit.
	g.stage = .stopped
	g.lines = []
	g.held = []
	g.held_units = 0
	g.interrupts = []
	out << PromptIntent{ kind: .exit, code: code, data: prompt_reset }
}

fn (mut g TerminalPrompt) input(text string, mut out []PromptIntent) {
	g.interrupts = g.interrupts.filter(g.now_ms - it < 1000)
	for ch in text {
		if ch != 3 { continue }
		g.interrupts << g.now_ms
		if g.stage == .asking || g.interrupts.len >= 3 {
			g.end(130, mut out)
			return
		}
	}
	if g.stage != .asking {
		out << PromptIntent{ kind: .input, data: text }
		return
	}
	if g.now_ms < g.ready { return }
	out << g.screen(prompt_rows(g.lines, g.columns), false)
	g.lines = []
	if text == 'y' || text == 'Y' {
		g.stage = .pending
		out << PromptIntent{ kind: .yes, ticket: g.ticket }
	} else {
		out << PromptIntent{ kind: .no, ticket: g.ticket }
		g.release(mut out)
	}
}

fn prompt_question(req BridgeRequest, columns int, windows bool) ![]string {
	match req.kind {
		'copy' { return copy_question(req.text, columns) }
		'open' { return open_question(req.url) }
		'attach' { return attach_question(req.path, windows, false) }
		else { return error('Unsupported terminal action') }
	}
}

// advance uses monotonic delivery times. A positive answer holds frames
// until done with the same ticket, including while an action is pending.
// Stale completions cannot release frames over another question.
pub fn (mut g TerminalPrompt) advance(e PromptEvent) ![]PromptIntent {
	mut out := []PromptIntent{}
	if g.stage == .stopped { return out }
	if e.kind == .stop {
		g.end(0, mut out)
		return out
	}
	if e.at_ms < g.now_ms || e.at_ms > max_i64 - prompt_guard_ms {
		return error('Invalid prompt time')
	}
	if e.kind == .input && (e.data.len > max_pipe_header || !utf8.validate_str(e.data)) {
		return error('Invalid terminal input')
	}
	if e.kind == .resize && (e.columns < 0 || e.rows < 0 || e.columns > 9999 || e.rows > 9999) {
		return error('Invalid prompt dimensions')
	}
	g.now_ms = e.at_ms
	match e.kind {
		.request {
			if g.stage != .idle {
				out << PromptIntent{ kind: .refused }
				return out
			}
			g.ticket++
			lines := prompt_question(e.request, g.columns, e.windows) or {
				g.refuse(mut out)
				return out
			}
			g.can_recheck = e.request.kind == 'attach'
			g.windows = e.windows
			g.ask(lines, mut out)
		}
		.input { g.input(e.data, mut out) }
		.frame { g.frame(e.data, mut out) }
		.resize {
			g.columns = if e.columns == 0 { 80 } else { e.columns }
			g.rows = if e.rows == 0 { 24 } else { e.rows }
			if g.stage == .asking {
				rows := prompt_rows(g.lines, g.columns)
				if !g.fits(rows) {
					g.refuse(mut out)
					return out
				}
				out << g.screen(rows, true)
			}
			out << g.resized()
		}
		.linked {
			if g.stage != .pending || g.ticket != e.ticket || !g.can_recheck { return out }
			g.can_recheck = false
			lines := attach_question(e.data, g.windows, true) or {
				g.refuse(mut out)
				return out
			}
			g.ask(lines, mut out)
		}
		.done {
			if g.stage == .pending && e.ticket == g.ticket { g.release(mut out) }
		}
		.stop {}
	}
	return out
}
