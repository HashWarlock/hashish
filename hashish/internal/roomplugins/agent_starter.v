module roomplugins

// A V counter recipe. Only the checked plugin ID enters source code.
// Product-specific title and description remain JSON data.
fn agent_starter(manifest string, name string) map[string]string {
	return {
		'.editorconfig': 'root = true\n\n[*]\ncharset = utf-8\nend_of_line = lf\ninsert_final_newline = true\n\n[*.v]\nindent_style = tab\n'
		'.gitignore':    '/counter\n/counter.exe\n'
		'CHANGELOG.md':  '## 0.1.0\n\nAdded a counter with a text view.\n'
		'README.md':     '# ' + name + '\n\nSend `{}` to `status` or `increment`. The counter belongs to this worker and starts over on restart. Each response includes the value and a text label.\n\nSee [Testing](TESTING.md) before requesting publication.\n'
		'TESTING.md':    '# Testing\n\nUse the reviewed Hashish SDK on the V module path.\n\n```sh\nv test .\nv -o counter .\n```\n\nRun the binary through the Chord worker host. Confirm that a new worker starts at zero and that `increment` advances the value once.\n'
		'plugin.json':   manifest
		'v.mod':         "Module {\n\tname: 'counter'\n\tversion: '0.1.0'\n\tdependencies: []\n}\n"
		'plugin.v':      "module main\n\nconst plugin_name = '" + name + "'\n"
		'messages.v':    "module main\n\nconst count_label = 'Count'\n"
		'contract.v':    "module main

struct CounterView {
	value int
	label string
}

fn next_value(value int, method string, request string) !int {
	if request != '{}' || value < 0 { return error('Invalid counter request') }
	if method == 'status' { return value }
	if method != 'increment' || value == 2147483647 { return error('Cannot increment') }
	return value + 1
}
"
		'server.v':      "module main

import sdk.worker

fn main() {
	mut value := 0
	worker.serve(worker.Plugin{
		name: plugin_name
		members: ['status', 'increment']
		invoke: fn [mut value] (method string, request string) !string {
			value = next_value(value, method, request)!
			return render_count(value)
		}
	}) or { exit(1) }
}
"
		'server_test.v': "module main

fn test_increment() ! {
	assert next_value(0, 'increment', '{}')! == 1
	assert next_value(1, 'status', '{}')! == 1
	if _ := next_value(2147483647, 'increment', '{}') { assert false }
	if _ := next_value(1, 'increment', 'null') { assert false }
}
"
		'view.v':        "module main

import json2

fn render_count(value int) string {
	return json2.encode(CounterView{value, count_label + ' ' + value.str()})
}
"
		'view_test.v':   "module main

import json2

fn test_label() ! {
	view := json2.decode[CounterView](render_count(42))!
	assert view.value == 42
	assert view.label == 'Count 42'
}
"
	}
}
