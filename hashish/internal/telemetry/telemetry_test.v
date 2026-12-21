module telemetry

import hashish.internal.catalog { init_catalog, sync }
import hashish.internal.model { encode, field, sha, str_field }
import hashish.internal.storage { connect_sqlite, local }
import os
import rand

fn test_audit_trace_aggregates_and_filtering() ! {
	root := os.join_path(os.temp_dir(), 'hs-audit-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, {
		'id': 'p'
	})!
	first := sha('person 1')
	second := sha('person 2')
	t1 := rand.uuid_v4()
	t2 := rand.uuid_v4()
	empty := audit_report(root, '', '', 1)!.as_map()
	assert field(field(empty, 'summary').as_map(), 'events').int() == 0
	assert !os.exists(local(root, audit_database)!)
	for e in [
		AuditEvent{t1, first, 'master', 'workflow', '', 'started', 0},
		AuditEvent{t1, first, 'worker', 'node', 'context', 'started', 0},
		AuditEvent{t1, first, 'worker', 'node', 'context', 'success', 12},
		AuditEvent{t1, first, 'master', 'workflow', '', 'failure', 15},
		AuditEvent{t2, second, 'analyst', 'run', '', 'denied', 3},
		AuditEvent{rand.uuid_v4(), 'anonymous', '', 'login', '', 'failure', 5},
	] {
		audit_event(root, e)!
	}
	sync(root)!
	report := audit_report(root, '', '', 2)!.as_map()
	summary := field(report, 'summary').as_map()
	assert field(summary, 'events').int() == 6
	assert field(summary, 'traces').int() == 3
	assert field(summary, 'started').int() == 2
	assert field(summary, 'success').int() == 1
	assert field(summary, 'failure').int() == 2
	assert field(summary, 'denied').int() == 1
	assert field(summary, 'meanDurationMs').f64() == 8.75
	assert field(summary, 'maxDurationMs').int() == 15
	assert field(report, 'truncated').bool()
	recent := field(report, 'events').as_array()
	assert recent.len == 2
	assert str_field(recent[0].as_map(), 'user') == 'anonymous'
	assert str_field(recent[1].as_map(), 'trace') == t2
	assert str_field(recent[0].as_map(), 'at').ends_with('Z')
	assert field(recent[0].as_map(), 'seq').int() > field(recent[1].as_map(), 'seq').int()
	trace := audit_report(root, '', t1, 100)!.as_map()
	assert !field(trace, 'truncated').bool()
	actions := field(trace, 'actions').as_array()
	assert actions.len == 2
	assert str_field(actions[0].as_map(), 'action') == 'node'
	assert field(actions[0].as_map(), 'meanDurationMs').f64() == 12
	assert field(field(trace, 'summary').as_map(), 'meanDurationMs').f64() == 13.5
	assert field(audit_report(root, second, '', 10)!.as_map(), 'events').as_array().len == 1
	assert field(audit_report(root, first, t2, 10)!.as_map(), 'events').as_array().len == 0
	assert !encode(report).contains('person 2')
	$if !windows {
		assert os.lstat(local(root, audit_database)!)!.mode & 0o777 == 0o600
	}
}

fn test_audit_rejects_invalid_metadata_without_leaking_arguments() ! {
	root := os.join_path(os.temp_dir(), 'hs-invalid-audit-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	e := AuditEvent{rand.uuid_v4(), sha('tester'), 'master', 'workflow', 'node', 'success', 12}
	for invalid in [AuditEvent{ ...e, user: 'user@example.org' },
		AuditEvent{ ...e, action: 'Bearer secret' }, AuditEvent{ ...e, trace: '' },
		AuditEvent{ ...e, agent: 'private\nsecret' }, AuditEvent{ ...e, node: 'x'.repeat(129) },
		AuditEvent{ ...e, outcome: 'secret' }, AuditEvent{ ...e, duration_ms: -1 }] {
		audit_event(root, invalid) or {
			assert err.msg() == 'Invalid audit event'
			continue
		}
		assert false
	}
	if _ := audit_report(root, '', "' OR 1=1", 1) {
		assert false
	}
	if _ := audit_report(root, 'email@example.org', '', 10) {
		assert false
	}
	if _ := audit_report(root, '', '', 0) {
		assert false
	}
	if _ := audit_report(root, '', '', 501) {
		assert false
	}
	assert !os.exists(root)
}

fn test_audit_rejects_invalid_database_and_symlink() ! {
	root := os.join_path(os.temp_dir(), 'hs-audit-link-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	path := local(root, audit_database)!
	os.mkdir_all(os.dir(path), mode: 0o700)!
	e := AuditEvent{rand.uuid_v4(), sha('tester'), 'master', 'workflow', '', 'started', 0}
	os.write_file(path, 'invalid sqlite')!
	if _ := audit_report(root, '', '', 1) {
		assert false
	}
	audit_event(root, e) or {
		assert os.read_file(path)! == 'invalid sqlite'
		$if !windows {
			os.symlink(path, path + '-journal')!
			audit_event(root, e) or {
				assert err.msg().contains('Symlink')
				return
			}
			assert false
		}
		return
	}
	assert false
}

fn concurrent_audit_write(root string) bool {
	audit_event(root, AuditEvent{rand.uuid_v4(), sha('user'), 'test', 'run', '', 'success', 1}) or {
		return false
	}
	return true
}

fn test_audit_preserves_concurrent_writes() ! {
	root := os.join_path(os.temp_dir(), 'hs-audit-concurrent-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	assert concurrent_audit_write(root)
	mut writers := []thread bool{}
	for _ in 0 .. 6 { writers << spawn concurrent_audit_write(root) }
	results := writers.wait()
	assert results.all(it)
	report := audit_report(root, '', '', 10)!.as_map()
	assert field(report, 'events').as_array().len == 7
}

fn test_audit_detects_silently_dropped_insert() ! {
	root := os.join_path(os.temp_dir(), 'hs-audit-write-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	e := AuditEvent{rand.uuid_v4(), sha('tester'), 'master', 'workflow', '', 'started', 0}
	audit_event(root, e)!
	mut db := connect_sqlite(local(root, audit_database)!, storage.sqlite_read_write_create)!
	defer { db.close() }
	db.exec('CREATE TRIGGER suppress BEFORE INSERT ON activity BEGIN SELECT RAISE(IGNORE); END')!
	audit_event(root, e) or {
		assert err.msg() == 'Audit event was not recorded'
		return
	}
	assert false
}
