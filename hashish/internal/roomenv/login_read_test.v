module roomenv

import json2
import time

struct LoginExample {
	names   []string
	env     map[string]string
	shell   string
	home    string
	first   LoginAttempt
	retry   LoginAttempt
	attempt int
	kind    string
	values  map[string]string
	files   []string
	folders []string
	failed  bool
}

struct RegistryExample {
	names  []string
	env    map[string]string
	user   RegistryRead
	system RegistryRead
	values map[string]string
	failed bool
}

struct LoginInputs {
	env    map[string]string
	picked map[string]string
}

struct QueryExample {
	raw      string
	values   map[string]string
	expanded []string
}

struct LoginTrace {
	raw   string
	files []string
}

struct LoginLookup {
	user   string
	system string
	names  []string
	env    map[string]string
	values map[string]string
}

struct LoginExamples {
	revision string
	cases    int
	reads    []LoginExample
	windows  []RegistryExample
	starts   []LoginInputs
	traces   []LoginTrace
	parses   []QueryExample
	lookups  []LoginLookup
}

fn test_pinned_login_shell_and_registry_reads() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomenv/testdata/pi-login-read.json').to_string()
	suite := json2.decode[LoginExamples](data, strict: true)!
	assert suite.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert suite.cases == 14 && suite.reads.len == 8 && suite.windows.len == 4
	assert suite.starts.len == 2 && suite.traces.len == 2
	assert suite.parses.len == 3 && suite.lookups.len == 1
	mut failures := 0
	for row in suite.reads {
		got := login_read(row.shell, row.home, row.env, row.names, row.first, row.retry) or {
			assert row.failed && err.msg() == invalid_setting
			failures++
			continue
		}
		assert !row.failed
		assert got.kind == row.kind && got.attempt == row.attempt
		assert got.values == row.values
		assert got.files == row.files && got.folders == row.folders
	}
	for row in suite.windows {
		got := registry_read(row.names, row.user, row.system, row.env, row.names) or {
			assert row.failed && err.msg() == invalid_setting
			failures++
			continue
		}
		assert !row.failed && got == row.values
	}
	assert failures == 3
	for row in suite.starts {
		assert shell_plan('/bin/sh', '/demo', row.env)!.picked == row.picked
	}
	for row in suite.traces {
		assert shell_sources(row.raw)! == row.files
	}
	for row in suite.parses {
		mut allowed := map[string]bool{}
		for name, _ in row.values { allowed[name] = true }
		got := registry_text(row.raw, allowed)!
		assert got.len == row.values.len
		for name, item in got {
			assert item.text == row.values[name]
			assert item.expand == (name in row.expanded)
		}
	}
	for row in suite.lookups {
		mut allowed := row.names.clone()
		allowed << row.env.keys()
		assert shell_values(row.names, ShellSnapshot{row.user, row.system, true, true, row.env, allowed})! == row.values
	}
	println('14 Pi cases, 8 shell reads, 4 registry reads, 8 direct projections')
}

fn test_incomplete_attempts_cannot_supply_values_or_paths() ! {
	partial := LoginAttempt{completed: true, records: {'A': 'old'}, trace: '+/stale:1> <sourcetrace>'}
	retry := LoginAttempt{
		completed: true
		marker: true
		trace: '+/ready:1> <sourcetrace>'
		records: {'A': 'first\nsecond\n\n', 'B': '\n', 'OTHER': 'hidden'}
	}
	got := login_read('/bin/zsh', '/demo', {}, ['A', 'B', 'C'], partial, retry)!
	assert got.attempt == 2 && got.values == {'A': 'first\nsecond\n', 'B': ''}
	assert got.files.first() == '/ready' && '/stale' !in got.files
	assert login_read('/bin/bash', '/demo', {}, ['A'], retry, partial)!.files.all(it != '/ready')
	assert login_read('/bin/nu', '/demo', {}, ['A'], retry, retry)!.values.len == 0
	assert login_read('/bin/sh', '/demo', {}, ['A'], partial, LoginAttempt{marker: true}) == none
	for name in ['', '2start', 'BAD-NAME', 'A B', 'A\nB', 'x'.repeat(129)] {
		assert login_read('/bin/sh', '/demo', {}, [name], retry, partial) == none
	}
	for value in ['bad\x00value', 'x'.repeat(32769)] {
		bad := LoginAttempt{completed: true, marker: true, records: {'A': value}}
		assert login_read('/bin/sh', '/demo', {}, ['A'], bad, retry) == none
	}
}

fn test_registry_requires_success_or_confirmed_absence_on_both_sides() ! {
	known := RegistryRead{completed: true, text: '    COLOR    REG_SZ    gold'}
	absent := RegistryRead{completed: true, code: 1, missing: true, text: '    COLOR    REG_SZ    stale'}
	assert registry_read(['color'], absent, known, {}, ['COLOR'])! == {'color': 'gold'}
	assert registry_read(['color'], absent, absent, {}, ['COLOR'])!.len == 0
	assert registry_read(['color'], absent, known, {}, []) == none
	for bad in [RegistryRead{}, RegistryRead{missing: true, code: 1},
		RegistryRead{completed: true, code: 1}, RegistryRead{completed: true, code: -1, missing: true}] {
		assert registry_read(['color'], bad, known, {}, ['COLOR']) == none
		assert registry_read(['color'], known, bad, {}, ['COLOR']) == none
	}
}

fn test_measure_approved_login_projection() ! {
	good := LoginAttempt{completed: true, marker: true, records: {'LANG': 'fr\n'}}
	mut times := []i64{}
	for i in 0 .. 1100 {
		timer := time.new_stopwatch()
		read := login_read('/bin/zsh', '/demo', {}, ['LANG'], LoginAttempt{}, good)!
		ns := timer.elapsed().nanoseconds()
		assert read.attempt == 2 && read.values['LANG'] == 'fr'
		if i >= 100 { times << ns }
	}
	times.sort()
	println('1000 login projections in ns p50=${times[499]} p95=${times[949]} p99=${times[989]}')
}
