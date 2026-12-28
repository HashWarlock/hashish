module durable

import hashish.internal.contracts
import json2

// Use the same whitespace as JavaScript trim() for deciding which side of
// the answer a tool belongs on. Leave the answer's original bytes intact.
fn live_nonblank(text string) bool {
	for c in text.runes() {
		if c !in [9, 10, 11, 12, 13, 32, 160, 5760, 8232, 8233, 8239, 8287, 12288, 65279] && (c < 8192 || c > 8202) {
			return true
		}
	}
	return false
}

// Both the private stream and the signed-in room reader use this
// projection. A step contains no reasoning, tool payload or action.
fn live_rows(blocks []ProviderBlock, at i64, visible bool) map[string]json2.Any {
	mut before := []json2.Any{}
	mut after := []json2.Any{}
	mut text := []string{}
	mut thought := false
	mut has_text := false
	if visible {
		for block in blocks {
			match block.kind {
				'thinking' { thought = thought || (!block.redacted && live_nonblank(block.text)) }
				'text' {
					has_text = has_text || live_nonblank(block.text)
					text << block.text
				}
				else {}
			}
		}
	}
	if contracts.live_position(visible, thought, false, has_text) == 1 {
		before << json2.Any({
			'kind':      json2.Any('thought')
			'at':        at
			'id':        't:' + at.str()
			'streaming': blocks.len > 0 && blocks.last().kind == 'thinking'
		})
	}
	side := contracts.live_position(visible, false, true, has_text)
	if side != 0 {
		for block in blocks {
			if block.kind != 'toolcall' { continue }
			step := json2.Any({
				'kind':     json2.Any('call')
				'at':       at
				'id':       block.id
				'toolCall': block.id
				'name':     block.name
			})
			if side == 1 { before << step } else { after << step }
		}
	}
	return {
		'before': json2.Any(before)
		'text':   text.join('')
		'after':  after
	}
}

fn (mut p ProviderState) check_live() ! {
	if p.phase < 0 || !p.allowed() {
		p.invalidate()
		return error(stream_invalid)
	}
}

// Bind this handle to one timestamp on first presentation. Once the
// transcript includes that answer, no lagging snapshot can bring it back.
pub fn (s ProviderStream) transcript(at i64, committed_at []i64) !json2.Any {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	p.check_live()!
	if at < 0 || at > 9007199254740991 || (p.display_at >= 0 && p.display_at != at) {
		return error(stream_invalid)
	}
	p.display_at = at
	p.committed = p.committed || at in committed_at
	return json2.Any(live_rows(p.blocks, at, contracts.live_visible(p.phase, at, p.committed)))
}

// Only the holder of the private stream can inspect a selected partial.
// Detached arguments are provisional and confer no right to run a tool.
pub fn (s ProviderStream) live_tool(at i64, id string) !json2.Any {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	p.check_live()!
	visible := contracts.live_visible(p.phase, p.display_at, p.committed)
	for block in p.blocks {
		if contracts.live_call(visible, p.display_at, at, block.kind == 'toolcall' && block.id == id) {
			return block.value()
		}
	}
	return error(stream_invalid)
}
