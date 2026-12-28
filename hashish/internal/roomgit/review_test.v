module roomgit

import hashish.internal.contracts

fn safe_field(text string) bool {
	return text != 'restricted'
}

fn test_change_records_are_paired_by_name_and_original_path() {
	rows := tracked('R100\x00a\x00b\x00C050\x00a\x00c\x00M\x00d\x00',
		'-\t-\td\x001\t2\t\x00a\x00b\x003\t4\t\x00a\x00c\x00')!
	assert rows == [Change{'b', 'renamed', 'a', 1, 2, false},
		Change{'c', 'copied', 'a', 3, 4, false}, Change{'d', 'modified', '', 0, 0, true}]
	for stats in ['', '1\t2\tb', '1\t-\tb\x00', '1\t2\tb\x00', '1\t2\t\x00a\x00',
		'1\t2\t\x00other\x00b\x00', '0\t1\t\x00a\x00b\x000\t1\tb\x00'] {
		if _ := tracked('R100\x00a\x00b\x00', stats) { assert false }
	}
	for status in ['M\x00', 'R100\x00a\x00', 'A\x00a', '!\x00a\x00', 'M\x00a\x00D\x00a\x00'] {
		if _ := tracked(status, '1\t2\ta\x00') { assert false }
	}
	assert decimal('2147483647')! == 2147483647
	for value in ['2147483648', '-1', '+1', '', '00', '4294967296', '1224x'] {
		if n := decimal(value) { assert false, 'Unexpected count for [${value}] as ${n}' }
	}
}

fn test_protected_renames_survive_combined_diff_rewrites() {
	hidden := hidden_renames('RM edited\x00restricted\x00R  clean\x00allowed\x00?? new\x00',
		safe_field)!
	assert hidden == {'edited': true}
	for status in ['R  edited\x00', 'R  edited\x00\x00', 'M  \x00', '?? bad'] {
		if _ := hidden_renames(status, safe_field) { assert false }
	}
}

fn test_revision_identity_time_and_field_limits() {
	id := 'f'.repeat(40)
	assert commit_id(id) && commit_id('0'.repeat(64))
	assert !commit_id(id.to_upper()) && !commit_id('a'.repeat(7))
	good := '${id}\x00fffffff\x00Amelia\x001700000000\x00Review\x00'
	assert revisions(good, safe_field)! == [Revision{id, 'commit', 'fffffff', 'Review', 'Amelia',
		i64(1700000000000)}]
	for value in [good[..good.len - 1], good.replace('fffffff\x00Amelia', 'abc\x00Amelia'),
		good.replace('Review', 'restricted'), good.replace('Amelia', 'restricted'),
		good.replace('1700000000', '9223372036854776'), good.repeat(202)] {
		if _ := revisions(value, safe_field) { assert false }
	}
	assert clipped('a😀b', 2) == 'a'
	assert clipped('a😀b', 3) == 'a😀'
	assert path_order('a', 'aa') < 0
	assert path_order('😀', '\ue000') < 0
	assert path_order('同', '同') == 0
}

fn test_filter_drivers_are_bounded_and_cannot_include_config() {
	overrides := filter_flags('filter.x.clean\x00filter.x.smudge\x00remote.origin.url\x00')!
	assert overrides == ['-c', 'filter.x.clean=', '-c', 'filter.x.smudge=', '-c', 'filter.x.process=',
		'-c', 'filter.x.required=false']
	for key in ['include.path', 'includeIf.condition.path', 'core.worktree', 'remote.x.promisor',
		'filter.-bad=name.clean', 'filter..clean', 'filter.' + 'a'.repeat(65) + '.clean'] {
		if _ := filter_flags(key + '\x00') { assert false }
	}
	mut keys := ''
	for i in 0 .. 33 {
		keys += 'filter.name${i}.clean\x00'
	}
	if _ := filter_flags(keys) { assert false }
}

fn test_boundaries_for_production_git_decisions() {
	for mask in 0 .. 16 {
		a, b := mask & 1 != 0, mask & 2 != 0
		c, d := mask & 4 != 0, mask & 8 != 0
		assert contracts.git_access(a, b, c, d) == (mask == 15)
		assert contracts.git_patch_allowed(a, b, c, d) == (mask == 15)
	}
	assert contracts.git_before(false, true, true, false, true) == 1
	assert contracts.git_before(false, true, false, false, true) == 0
	assert contracts.git_before(false, true, true, true, true) == 0
	assert contracts.git_range(201, 200, 0, true)
	assert !contracts.git_range(201, 0, 200, true)
	assert !contracts.git_range(202, 201, 0, true)
	assert contracts.git_visible(201, true) == 200
	assert contracts.git_visible(3001, false) == 3000
	assert contracts.git_capture(14999, 65536, 4096, 4096, 8192, false) == 0
	assert contracts.git_capture(14999, 65536, 4097, 4096, 8192, false) == -1
	assert contracts.git_capture(14999, 65536, 4097, 4096, 8192, true) == 1
	assert contracts.git_capture(15000, 0, 0, 1, 8192, true) == -1
	assert contracts.git_capture(0, 65537, 0, 1, 8192, true) == -1
	assert contracts.git_patch_exit(true, 1) && !contracts.git_patch_exit(false, 1)
	assert contracts.git_count_untracked(199, 1048576, true)
	assert !contracts.git_count_untracked(200, 1048576, true)
	assert !contracts.git_count_untracked(199, 1048577, true)
	assert !contracts.git_group(99, false, false, false)
	assert contracts.git_group(100, false, false, false)
	assert !contracts.git_group(100, false, true, false)
	assert under('foo/bar/a', {'foo/bar': 100})
	assert !under('foo/bar2/a', {'foo/bar': 100})
}
