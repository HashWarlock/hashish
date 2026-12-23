module chord

import encoding.hex
import json2

struct PromptFixture {
	revision  string
	questions []PromptQuestion
	paths     []PromptPath
	wrapping  []PromptWrapping
	traces    []PromptTrace
}

struct PromptQuestion {
	request string
	text    string
	columns int
	windows bool
	lines   []string
}

struct PromptPath {
	text    string
	windows bool
	allowed bool
}

struct PromptWrapping {
	columns int
	lines   []string
	rows    []string
}

struct PromptTrace {
	name  string
	steps []PromptStep
}

struct PromptStep {
	event   PromptInput
	actions []PromptOutput
}

struct PromptInput {
	kind    PromptEventKind
	at_ms   i64
	text    string
	count   int = 1
	request string
	ticket  u64
	columns int
	rows    int
}

struct PromptOutput {
	kind    PromptAction
	ticket  u64
	columns int
	rows    int
	code    int
	text    string
}

fn prompt_sample(kind string, text string) BridgeRequest {
	return BridgeRequest{
		kind: kind
		text: if kind == 'copy' { text } else { '' }
		url:  if kind == 'open' { text } else { '' }
		path: if kind == 'attach' { text } else { '' }
	}
}

fn prompt_hex(lines []string) []string {
	return lines.map(hex.encode(it.bytes()))
}

fn test_terminal_prompt_replays_pinned_actions_and_launcher() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-tui-prompt.json').to_string()
	fixture := json2.decode[PromptFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.wrapping.len == 6
	for row in fixture.wrapping {
		mut lines := []string{}
		for line in row.lines {
			lines << hex.decode(line)!.bytestr()
		}
		assert prompt_hex(prompt_rows(lines, row.columns)) == row.rows
	}
	assert fixture.paths.len == 56
	for i, row in fixture.paths {
		ok := prompt_path_allowed(hex.decode(row.text)!.bytestr(), row.windows)
		assert ok == row.allowed, 'Path ' + i.str()
	}
	assert fixture.questions.len == 151
	for i, row in fixture.questions {
		req := prompt_sample(row.request, hex.decode(row.text)!.bytestr())
		actual := prompt_question(req, row.columns, row.windows) or { []string{} }
		assert prompt_hex(actual) == row.lines, 'Question ' + i.str()
	}
	assert fixture.traces.len == 23
	mut steps := 0
	mut effects := 0
	mut after_exit := 0
	for trace in fixture.traces {
		mut gate := TerminalPrompt{}
		for i, step in trace.steps {
			label := trace.name + ' ' + i.str()
			e := step.event
			assert e.count > 0 && e.count <= max_held_units, label
			data := hex.decode(e.text)!.bytestr().repeat(e.count)
			actual := gate.advance(PromptEvent{
				kind:    e.kind
				at_ms:   e.at_ms
				request: prompt_sample(e.request, data)
				data:    data
				ticket:  e.ticket
				columns: e.columns
				rows:    e.rows
			})!
			steps++
			// The pinned launcher's finally block flushes a queued write
			// after reset. A terminal returned to the shell is no longer ours.
			if e.kind == .stop {
				assert step.actions.len == 2 && step.actions[0].kind == .exit
				assert step.actions[1].kind == .write && step.actions[1].text == '70656e64696e67'
				assert actual.len == 1 && actual[0].kind == .exit
				after_exit++
			} else {
				assert actual.len == step.actions.len, label
			}
			for j, got in actual {
				want := step.actions[j]
				assert got.kind == want.kind, label
				assert got.columns == want.columns && got.rows == want.rows, label
				assert got.ticket == want.ticket && got.code == want.code, label
				assert hex.encode(got.data.bytes()) == want.text, label
				effects++
			}
		}
	}
	assert steps == 105 && effects == 122 && after_exit == 1
}

fn test_terminal_prompt_requires_a_second_answer_for_link_targets() ! {
	mut gate := TerminalPrompt{}
	first := gate.advance(PromptEvent{ kind: .request, request: prompt_sample('attach', '/docs/review.md') })!
	assert first.len == 1 && first[0].kind == .draw && first[0].ticket == 1
	before := gate.advance(PromptEvent{ kind: .linked, ticket: 1, data: '/elsewhere/notes.md' })!
	assert before.len == 0
	yes := gate.advance(PromptEvent{ kind: .input, at_ms: 300, data: 'Y' })!
	assert yes.last().kind == .yes && yes.last().ticket == 1
	second := gate.advance(PromptEvent{ kind: .linked, at_ms: 320, ticket: 1, data: '/elsewhere/notes.md' })!
	assert second.len == 1 && second[0].kind == .draw && second[0].ticket == 1
	shown := second[0].data.contains('File: notes.md') && second[0].data.contains('In:   /elsewhere')
		&& second[0].data.contains('It links here. Attach this file? [y/N]')
	assert shown
	for event in [
		PromptEvent{ kind: .done, at_ms: 321, ticket: 1 },
		PromptEvent{ kind: .frame, at_ms: 322, data: 'held' },
		PromptEvent{ kind: .input, at_ms: 619, data: 'Y' },
	] {
		ignored := gate.advance(event)!
		assert ignored.len == 0
	}
	denied := gate.advance(PromptEvent{ kind: .input, at_ms: 620, data: 'N' })!
	assert denied.map(it.kind) == [PromptAction.clear, .no, .write, .resize]
	assert denied[2].data == 'held'
	expected := PromptFileIdentity{ device: 1, inode: 2 }
	for bytes in [i64(0), i64(max_terminal_attachment)] {
		assert prompt_file_matches(expected, expected, true, bytes)
	}
	assert !prompt_file_matches(expected, expected, false, 0)
	assert !prompt_file_matches(expected, expected, true, -1)
	assert !prompt_file_matches(expected, expected, true, max_terminal_attachment + 1)
	assert !prompt_file_matches(expected, PromptFileIdentity{ device: 1, inode: 3 }, true, 0)
	assert !prompt_file_matches(expected, PromptFileIdentity{ device: 2, inode: 2 }, true, 0)
}

fn test_terminal_prompt_refuses_ambiguous_targets_and_invalid_inputs() ! {
	for url in ['https://example.test/a/../b', 'https://example.test/%2e%2e/b',
		'https://u@example.test/', 'https://example.test:443/', 'https://EXAMPLE.test/',
		'https://example.test\\x', 'https://example.test:12:34', 'https://example.test/%20 x',
		'https://127.1/', 'http://0x7f/'] {
		if _ := open_question(url) {
			assert false
		}
	}
	for name in ['C:\\x\\..\\y', 'C:\\lpt9.log', 'C:\\dir\\CON', 'C:relative', '\\\\server\\a',
		'C:\\x:stream'] {
		if _ := attach_question(name, true, false) {
			assert false
		}
	}
	for name in ['relative', '/a/../b', '/a//b', '/a/', '/x\u200b', '/x\n'] {
		if _ := attach_question(name, false, false) {
			assert false
		}
	}
	for text in [[u8(0xff)].bytestr(), 'x'.repeat(max_pipe_header + 1)] {
		if _ := copy_question(text, 80) {
			assert false
		}
	}
	mut gate := TerminalPrompt{}
	first := gate.advance(PromptEvent{ kind: .request, at_ms: 100, request: prompt_sample('copy', 'a') })!
	assert first.len == 1
	for event in [
		PromptEvent{ kind: .input, at_ms: 99, data: 'y' },
		PromptEvent{ kind: .input, at_ms: max_i64, data: 'y' },
		PromptEvent{ kind: .input, at_ms: 101, data: [u8(0xff)].bytestr() },
		PromptEvent{ kind: .resize, at_ms: 101, rows: -1 },
		PromptEvent{ kind: .resize, at_ms: 101, columns: 10000 },
	] {
		if _ := gate.advance(event) {
			assert false
		}
	}
	assert gate.now_ms == 100 && gate.stage == .asking
	refused := gate.advance(PromptEvent{ kind: .resize, at_ms: 200, columns: 11, rows: 90 })!
	assert refused.map(it.kind) == [PromptAction.refused, .resize]
	assert gate.stage == .idle
}

fn test_terminal_prompt_bounds_pending_frames_and_ignores_stale_completion() ! {
	mut gate := TerminalPrompt{}
	for i in [0, 1] {
		now := i * 400
		gate.advance(PromptEvent{ kind: .request, at_ms: now, request: prompt_sample('open', 'https://example.test/') })!
		yes := gate.advance(PromptEvent{ kind: .input, at_ms: now + 300, data: 'y' })!
		assert yes.last().kind == .yes && yes.last().ticket == u64(i + 1)
		if i == 0 {
			gate.advance(PromptEvent{ kind: .done, at_ms: 300, ticket: 1 })!
		}
	}
	for _ in 0 .. max_held_frames + 1 {
		gate.advance(PromptEvent{ kind: .frame, at_ms: 701, data: 'a' })!
	}
	assert gate.held.len == max_held_frames
	stale := gate.advance(PromptEvent{ kind: .done, at_ms: 702, ticket: 1 })!
	assert stale.len == 0 && gate.stage == .pending
	stop := gate.advance(PromptEvent{ kind: .stop })!
	assert stop.len == 1 && stop[0].kind == .exit && stop[0].code == 0
	assert gate.held.len == 0 && gate.held_units == 0
	late := gate.advance(PromptEvent{ kind: .done, ticket: 2 })!
	assert late.len == 0
}
