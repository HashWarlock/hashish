module roomservice

import hashish.internal.contracts
import hashish.internal.nativefs
import json2
import os
import time

struct ServiceCase {
	initial string
	action  string
	state   string
	refused bool
	events  []string
	exit    int
	after   string
	port    int
	pid     int
	host    string
	started i64
}

struct Reference {
	revision string
	cases    []ServiceCase
}

fn status_fixture(initial string) Report {
	challenge := 'a'.repeat(64)
	generation := 'b'.repeat(64)
	body := [challenge, generation, 'c'.repeat(64), '120', '12120', '1700000000120'].join('\n')
	reply := if initial == 'silent' { '' } else { body }
	intent := if initial == 'unproven' { 'd'.repeat(64) } else { generation }
	return decode(reply, challenge, intent, initial != 'none')
}

fn test_pinned_service_status_launch_stop_and_restart() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomservice/testdata/service.json').to_string()
	data := json2.decode[Reference](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.cases.len == 16
	mut seen := map[string]bool{}
	for row in data.cases {
		key := row.initial + '/' + row.action
		assert key !in seen
		seen[key] = true
		report := status_fixture(row.initial)
		fields := report.result()
		assert fields['state']!.str() == row.state
		if row.action == 'status' {
			assert row.exit == if report.state == 1 { 0 } else { 1 }
			if row.state == 'running' {
				assert fields['pid']!.i64() == row.pid && fields['port']!.i64() == row.port
				assert fields['host']!.str() == row.host && fields['startedAt']!.i64() == row.started
				assert fields.len == 5
			} else {
				assert fields.len == 1
			}
			continue
		}
		step := contracts.service_plan(row.action, report.state, true, true)
		assert (step == 0) == row.refused
		mut events := []string{}
		mut after := row.initial
		mut retired := false
		if step == 3 || step == 4 {
			assert contracts.service_stop(report.state, true, true)
			events << 'stop'
			assert !contracts.service_spawn(step, false, true)
			events << 'released'
			retired = true
			after = 'none'
		}
		if contracts.service_spawn(step, after == 'none', retired) {
			events << 'spawn'
			after = 'running'
		}
		assert events == row.events && after == row.after
	}
}

fn test_no_status_fields_from_stale_malformed_or_unowned_replies() {
	a, b := 'a'.repeat(64), 'b'.repeat(64)
	good := [a, b, b, '7', '65535', '9007199254740991'].join('\n')
	assert decode(good, a, b, true).state == 1
	assert decode(good, a, b, false).state == 0
	assert decode(good, b, b, true).state == 2
	assert decode(good, a, a, true).state == 3
	for bad in ['', good + '\n', good.replace(b, 'X'.repeat(64)), good.replace('\n7\n', '\n1\n'),
		good.replace('65535', '65536'), good.replace('65535', '0'), good.replace('65535', '080'),
		good.replace('65535', '80\r'), good.replace('9007199254740991', '9007199254740992'),
		good.replace('9007199254740991', '-1'), good.replace('65535', '9'.repeat(100))] {
		result := decode(bad, a, b, true)
		assert result.state != 1 && result.result().len == 1
		assert result.pid == 0 && result.port == 0 && result.instance == ''
	}
}

fn test_command_guard_and_owner_lease_are_independent_and_cover_drain() ! {
	dir := os.join_path(os.temp_dir(), 'vroom-' + fresh_id()!)
	os.mkdir(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	nativefs.check_service_dir(dir)!
	d := Directory{dir, fresh_id()!}
	command := d.exclusive()!
	defer { command.release() }
	assert d.busy(true)! && !d.busy(false)!
	owner := d.claim(false)!
	assert owner.held && d.busy(false)!
	instance, binding := fresh_id()!, fresh_id()!
	d.set('intent', instance)!
	mut host := &Host{
		dir:      d
		guard:    owner
		instance: instance
		binding:  binding
		attached: true
		metadata: [instance, binding, '2', '5000', '1'].join('\n')
	}
	rt := fresh_id()!
	d.set('ask', rt)!
	assert host.poll()!
	report := decode(d.read('reply')!, rt, instance, true)
	assert report.state == 1 && report.instance == instance
	d.set('reply', 'historical')!
	assert host.poll()! && d.read('reply')! == 'historical'
	if _ := d.retire(Report{ ...report, instance: fresh_id()! }, true) {
		assert false
	}
	assert d.read('intent')! == instance
	d.set('intent', 'stopped')!
	assert !host.poll()!
	assert d.busy(false)!
	host.close()
	assert !d.busy(false)! && d.busy(true)!
	assert d.probe('')!.state == 0
	if _ := d.set('reply', 'x'.repeat(513)) {
		assert false
	}
	os.write_file(os.join_path(dir, 'reply'), 'x'.repeat(513))!
	if _ := d.read('reply') {
		assert false
	}
	$if !windows {
		os.chmod(dir, 0o755)!
		if _ := nativefs.check_service_dir(dir) {
			assert false
		}
		os.chmod(dir, 0o700)!
		os.symlink(os.join_path(dir, 'intent'), os.join_path(dir, 'linked'))!
		if _ := d.read('linked') {
			assert false
		}
	}
}

fn test_measure_bound_status_decode() ! {
	if os.getenv('HASHISH_SERVICE_BENCH') != '1' { return }
	raw := [fresh_id()!, fresh_id()!, fresh_id()!, '120', '12120', '1700000000120']
	frame := raw.join('\n')
	println('trial,decisions,elapsed_ns')
	for trial in -9 .. 101 {
		t := time.new_stopwatch()
		for i in 0 .. 1000 {
			r := decode(frame, raw[0], raw[1], true)
			assert contracts.service_plan('start', r.state, true, r.binding == raw[2]) == 1
			assert contracts.service_plan('restart', r.state, true, true) == 4
			assert contracts.service_plan('stop', r.state, false, false) == 3
		}
		println('${trial},1000,${t.elapsed().nanoseconds()}')
	}
}
