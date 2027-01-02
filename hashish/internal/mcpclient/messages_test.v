module mcpclient

import json2

struct McpLabelSample {
	key string
	arity int
	translated string
}

struct McpTransportPair {
	a Transport
	b Transport
	equal bool
}

struct McpProblemSample {
	kind string
	code string
	transport string
	status int
	key string
}

struct McpStatusSample {
	status string
	provided bool
	key string
}

struct McpMessageSamples {
	revision string
	tests []string
	labels []McpLabelSample
	transports []McpTransportPair
	statuses []McpStatusSample
	cases []McpProblemSample
}

fn mcp_samples() !McpMessageSamples {
	data := $embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-messages.json').to_string()
	f := json2.decode[McpMessageSamples](data)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && f.tests.len == 7
	return f
}

fn test_mcp_messages_and_overrides() ! {
	f := mcp_samples()!
	assert f.labels.len == 83 && messages_en.len == f.labels.len
	mut translations := map[string]string{}
	for label in f.labels { translations[label.key] = 'xx ' + label.key }
	for label in f.labels {
		values := if label.arity == 1 { ['1'] } else { []string{} }
		english := mcp_message(label.key, values, map[string]string{})!
		assert english != '' && english != label.key && !english.contains('{0}')
		assert mcp_message(label.key, values, translations)! == label.translated
	}
	empty := map[string]string{}
	assert mcp_message('connectedTools', ['1'], empty)! == 'Connected · 1 tool'
	assert mcp_message('connectedTools', ['2'], empty)! == 'Connected · 2 tools'
	assert mcp_message('signInRequestTitle', [''], empty)! == 'Sign in to an MCP server'
	assert mcp_message('managedBy', ['A {0}'], {'managedBy':'Via {0}'})! == 'Via A {0}'
	if _ := mcp_message('unknown', [], empty) { assert false }
	if _ := mcp_message('tools', ['bad'], empty) { assert false }
	if _ := mcp_message('managedBy', ['a'], {'managedBy':'{0}{0}'}) { assert false }
	if _ := mcp_message('managedBy', ['a\nb'], empty) { assert false }
	if _ := mcp_message('httpStatus', ['4xx'], empty) { assert false }
	println('PASS all 83 catalog entries, alternate messages, interpolated values and invalid inputs')
}

fn test_mcp_connection_problems() ! {
	f := mcp_samples()!
	assert f.transports.len == 5 && f.statuses.len == 3 && f.cases.len == 38
	for pair in f.transports { assert (pair.a == pair.b) == pair.equal }
	empty := map[string]string{}
	for sample in f.statuses {
		fail := ConnectionFailure{kind: if sample.provided { 'closed' } else { '' }}
		assert connection_problem(sample.status, 'http', fail, empty)!.key == sample.key
	}
	for row in f.cases {
		fail := ConnectionFailure{row.kind,row.code,row.status}
		got := connection_problem('failed', row.transport, fail, empty)!
		assert got.key == row.key && got.message != '', row.kind
		if row.key == 'httpStatus' { assert got.message.contains(row.status.str()) }
		if row.code == 'ECONNREFUSED' { assert got.details == row.code }
		assert connection_problem('connected', row.transport, fail, empty)! == PublicProblem{}
	}
	println('PASS 5 transport and 3 status comparisons plus 38 pinned failure classifications')
}

fn test_mcp_status_never_echoes_provider_output() ! {
	bad := 'https://account:private@host.example.org/<script>'
	fail := ConnectionFailure{kind: 'fetch', code: bad}
	view := ServerObservation{status: 'failed', failure: fail}
	rendered := settings_tools(view, 'http')!
	assert rendered.contains('unreachable')
	assert !rendered.contains('private') && !rendered.contains('host.example.org') && !rendered.contains('<script>')
	assert !fail.str().contains(bad)
	assert !settings_tools(ServerObservation{...view, status: 'connected'}, 'http')!.contains('unreachable')
	assert connection_problem('failed','stdio',ConnectionFailure{kind:'closed'},
		{'exited':'Program ended.'})!.message == 'Program ended.'
	if _ := connection_problem('invalid', 'http', fail, map[string]string{}) { assert false }
	println('PASS controlled diagnostic detail, stale warning removal, status validation and private error data')
}
