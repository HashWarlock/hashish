module testing

import json2

struct KeptTeardown {
	revision string
	closes   []string
	errors   int
}

@[heap]
struct KeptScopeLog {
mut:
	seen []string
}

fn test_scoped_terminal_cleanup() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-terminal-machines.json').to_string()
	trace := json2.decode[KeptTeardown](data)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut log := &KeptScopeLog{}
	id := '33333333-3333-4333-8333-333333333333'
	expected := 'pi.terminals.kept:' + id
	resources := [Cleanup(fn [mut log] () ! {
		log.seen << 'page'
		return error('sensitive details')
	}), Cleanup(fn [mut log] () ! {
		log.seen << 'server'
	})]
	list := fn [expected] (scope string) ![]string {
		assert scope == expected
		return ['first', 'refused', 'ended', 'detached']
	}
	close := fn [mut log, expected] (scope string, key string) ! {
		assert scope == expected
		log.seen << key
		if key == 'refused' { return error('private') }
	}
	if _ := close_terminal_scope(id, resources, list, close) {
		assert false
	} else {
		assert err is CaseFailure
		if err is CaseFailure {
			assert err.report.failed.len == trace.errors
			assert err.report.failed == ['resource-0', 'terminal-1']
		}
		assert !err.msg().contains('sensitive') && !err.msg().contains('private')
	}
	assert log.seen == trace.closes
	if _ := close_terminal_scope('bad', resources, list, close) {
		assert false
	}
	assert log.seen == trace.closes
	if _ := close_terminal_scope(id, [], fn (_ string) ![]string {
		return error('private')
	}, close) {
		assert false
	} else {
		assert err.msg() == 'terminal teardown failed [list]'
	}
	assert log.seen == trace.closes
	println('PASS Pi test scope teardown order, aggregate failures and isolation')
}
