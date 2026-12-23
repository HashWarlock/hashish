module chord

fn test_worker_runs_start_snapshot_keeps_build_identity_but_never_failure_contents() {
	first := WorkerScript{ name: 'notes', digest: 'notes-v1', dir: '/site/plugins/notes' }
	second := WorkerScript{ name: '@org/inbox', digest: 'inbox-v1', dir: '/site/plugins/@org/inbox' }
	broken := WorkerScript{ name: 'calendar', dir: '/site/plugins/calendar', failed_id: 42 }
	mut desired := [first, second, broken]
	start := start_set_of(desired)
	assert start.scripts.len == 2
	assert start.scripts['notes'].digest == 'notes-v1'
	assert start.scripts['@org/inbox'].dir? == second.dir
	assert 'calendar' !in start.scripts
	assert start.failed.keys() == [u64(42)]
	assert same_start(start, desired)
	assert same_start(start, [broken, second, first])
	// A retry of the same failing input gets a new build object.
	desired[2] = WorkerScript{ ...broken, failed_id: 43 }
	assert !same_start(start, desired)
	assert !runs_all(start.scripts, [first, second, broken])
	// Even a registration with the right name and directory cannot make
	// a failed build count as a running script.
	mut reported := start.scripts.clone()
	reported['calendar'] = LoadedScript{ digest: 'calendar-v1', dir: broken.dir }
	assert !runs_all(reported, [first, second, broken])
	fixed := WorkerScript{ name: 'calendar', digest: 'calendar-v1', dir: broken.dir }
	assert !same_start(start, [first, second, fixed])
	assert runs_all(reported, [first, second, fixed])
	assert start.scripts.len == 2
}

fn test_worker_runs_require_the_same_directory_digest_name_and_cardinality() {
	p := WorkerScript{ name: 'notes', digest: 'v1', dir: '/blue/plugins/notes' }
	q := WorkerScript{ name: 'chat', digest: 'v2', dir: '/blue/plugins/chat' }
	start := start_set_of([p, q])
	assert same_start(start, [q, p]) && runs_all(start.scripts, [q, p])
	for changed in [
		[WorkerScript{ ...p, dir: '/green/plugins/notes' }, q],
		[WorkerScript{ ...p, dir: '/blue/plugins/Notes' }, q],
		[WorkerScript{ ...p, digest: 'v3' }, q],
		[WorkerScript{ ...p, name: 'renamed' }, q],
		[p],
		[p, q, WorkerScript{ ...q, name: 'mirror' }],
	] {
		assert !same_start(start, changed)
		assert !runs_all(start.scripts, changed)
	}
	mut report := start.scripts.clone()
	report['notes'] = LoadedScript{ digest: p.digest }
	assert !runs_all(report, [p, q])
	report['notes'] = LoadedScript{ digest: p.digest, dir: '/green/plugins/notes' }
	assert !runs_all(report, [p, q])
}

fn test_worker_runs_snapshot_does_not_follow_mutations_in_the_desired_set() {
	p := WorkerScript{ name: '@org/messages', digest: 'abc', dir: r'C:\apps\plugins\@org\messages' }
	mut desired := [p]
	start := start_set_of(desired)
	desired[0] = WorkerScript{ ...p, dir: r'D:\apps\plugins\@org\messages' }
	assert !same_start(start, desired)
	assert !runs_all(start.scripts, desired)
	assert same_start(start, [p])
	assert runs_all(start.scripts, [p])
}

fn test_worker_runs_empty_and_collapsed_start_sets_follow_map_and_set_semantics() {
	empty := start_set_of([])
	assert same_start(empty, []) && runs_all(empty.scripts, [])
	p := WorkerScript{ name: 'notes', digest: 'v1', dir: '/site/notes' }
	changed := WorkerScript{ ...p, digest: 'v2' }
	failed := WorkerScript{ name: 'calendar', failed_id: 1 }
	start := start_set_of([p, changed, failed, failed])
	assert start.scripts.len == 1 && start.failed.len == 1
	assert !same_start(start, [p, changed, failed, failed])
	assert same_start(start, [changed, failed])
	assert !same_start(start, [p, failed])
	assert !same_start(empty, [failed]) && !runs_all(empty.scripts, [failed])
}
