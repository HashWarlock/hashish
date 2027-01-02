module roomplugins

import hashish.internal.chord
import json2

struct HostReplay {
	op         string
	session    string
	generation i64
	items      []FailedPlugin
	served     []string
	published  PublishedScripts
	news       []FailedPlugin
	after      FailureView
}

struct FailureCase {
	title string
	steps []HostReplay
}

struct RunCheck {
	running map[string]chord.LoadedScript
	scripts []chord.WorkerScript
	result  bool
}

struct ErrorCheck {
	message     string
	code        string
	unprintable string
	result      []string
}

struct PageToolCheck {
	op      string
	errors  []PageErrorRow
	dropped int
	applied []AppliedErrors
	result  []string
}

struct FailureReplay {
	revision  string
	records   []FailureCase
	lines     []ErrorCheck
	runs      []RunCheck
	inventory []string
	controls  []PageToolCheck
}

fn test_live_hosts_against_pi() ! {
	data := json2.decode[FailureReplay]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-plugin-failures.json').to_string())!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.records.len == 18 && data.runs.len == 4
	mut count := 0
	access := ReportAccess{true, true, true, 1}
	for one in data.records {
		mut book := plugin_failures()
		for i, item in one.steps {
			match item.op {
				'server' { book.server_reported(item.items)! }
				'start' { book.web_started(item.served, item.items)! }
				'apply' { book.web_reported(item.items, item.published)! }
				'page' {
					assert book.page_failed(item.items, 1, access)! == item.news
				}
				else { book.worker(item.session, item.op, item.generation, item.items)! }
			}
			got := book.snapshot()
			assert got == item.after, '${one.title}, state ${i}'
			count++
		}
	}
	assert count == 79
	for call in data.runs {
		assert chord.runs_all(call.running, call.scripts) == call.result
	}
	assert data.lines.len == 14
	for line in data.lines {
		assert failure_lines(line.message, line.code, line.unprintable)! == line.result
	}
	assert data.inventory == control_tool_names() && data.inventory.len == 13
	assert data.controls.len == 5
	for item in data.controls {
		if item.op == 'errors' {
			assert page_error_lines(item.errors, item.dropped) == item.result
		} else {
			line := applied_errors_line(item.applied) or { '' }
			assert line == item.result.join('')
		}
	}
	println('Matched 79 Pi host states, 4 worker checks, 14 exception cases, 13 control names and 5 agent displays.')
}

fn test_reports_are_bound_atomic_and_detached() ! {
	mut book := plugin_failures()
	book.web_started(['x', 'y'], [])!
	a := ReportAccess{true, true, true, 1}
	mut lines := ['first']
	f := FailedPlugin{'x', lines}
	for grant in [ReportAccess{false, true, true, 1}, ReportAccess{true, false, true, 1},
		ReportAccess{true, true, false, 1}, ReportAccess{true, true, true, 2}] {
		if _ := book.page_failed([f], 1, grant) {
			assert false
		}
	}
	initial := book.snapshot()
	assert initial.failing.len == 0
	for bad in [FailedPlugin{'y', ['Bearer private']}, FailedPlugin{'../', ['issue']},
		FailedPlugin{'y', ['a\nb']}, FailedPlugin{'y', ['x'.repeat(2049)]}] {
		if _ := book.page_failed([f, bad], 1, a) {
			assert false
		}
		assert book.snapshot() == initial
	}
	news := book.page_failed([f, f], 1, a)!
	assert news.len == 1
	lines[0] = 'caller edit'
	before := book.snapshot()
	assert before.loads[0].lines[0] == 'first'
	book.server_reported([FailedPlugin{'x', ['x failed']}, FailedPlugin{'z', ['z failed']}])!
	book.worker('server', 'ready', 1, [FailedPlugin{'hidden', ['not in status']}])!
	assert book.snapshot().failing == ['x', 'z']
	if _ := book.web_reported([], PublishedScripts{ added: ['x'], removed: ['x'] }) {
		assert false
	}
	assert book.snapshot().loads == before.loads
	assert page_error_lines([PageErrorRow{ actor: 'worker', count: 1, pages: 1, kind: 'log', message: 'Oops' }], 0)[0].contains('(worker), last 00:00:00Z')
}
