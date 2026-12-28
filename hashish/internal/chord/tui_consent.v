module chord

// Live actions need a fully visible target. Keep the pure Pi prompt
// renderer's preview semantics for callers that only compare questions.
import unicode

pub fn consent_target(request BridgeRequest, columns int, windows bool) !string {
	match request.kind {
		'copy' {
			text := request.text
			if text.len == 0 || text.len > 4096 { return error('Invalid selection') }
			lines := copy_question(text, columns)!
			if lines.len > 6 || text.count('\n') >= 5 { return error('Incomplete preview') }
			mut visible := 0
			for line in lines[..lines.len - 1] { visible += line.len - 2 }
			if visible != text.len - text.count('\n') { return error('Incomplete preview') }
			for ch in text.runes() {
				if ch != 10 && (hidden_prompt_character(ch) || (ch != 32 && unicode.is_space(ch))) {
					return error('Hidden text')
				}
			}
			return text
		}
		'open' {
			lines := open_question(request.url)!
			// Forward exactly the displayed href, including a root slash.
			href := lines[0][2..]
			for i, b in href {
				if b == 37 && (i + 2 >= href.len || !href[i + 1].is_hex_digit() || !href[i + 2].is_hex_digit()) {
					return error('Invalid browser address')
				}
			}
			return href
		}
		'attach' {
			attach_question(request.path, windows, false)!
			if windows {
				for part in request.path[3..].split('\\') {
					if part.contains_any('*?<>|"') || windows_device(part.all_before('.').trim_space())
						|| part.runes().any(it in [185, 178, 179]) {
						return error('Invalid file name')
					}
				}
			}
			return request.path
		}
		else { return error('Unsupported action') }
	}
}

// A lost grant invalidates the current prompt, including its held
// frames. Only the host can cancel the active ticket.
pub fn (mut g TerminalPrompt) cancel(ticket u64) []PromptIntent {
	mut out := []PromptIntent{}
	if g.stage !in [.asking, .pending] || ticket != g.ticket { return out }
	if g.stage == .asking { out << g.screen(prompt_rows(g.lines, g.columns), false) }
	g.held = []
	g.release(mut out)
	return out
}
