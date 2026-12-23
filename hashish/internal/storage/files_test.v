module storage

import hashish.internal.contracts
import os
import rand

fn test_only_a_complete_write_and_successful_close_can_publish() {
	for expected in [0, 1, 65536, max_int] {
		assert contracts.write_complete(expected, expected, 0)
		assert !contracts.write_complete(expected, expected - 1, 0)
		assert !contracts.write_complete(expected, expected, -1)
		assert !contracts.write_complete(expected, expected, 1)
	}
}

fn test_failed_exclusive_creation_preserves_the_original_file() ! {
	path := os.join_path(os.temp_dir(), 'hs-exclusive-' + rand.uuid_v4())
	write_new(path, 'original')!
	defer { os.rm(path) or {} }
	if _ := write_new(path, 'replacement') {
		assert false
	}
	assert os.read_file(path)! == 'original'
}

fn test_cache_metadata_checks_owner_links_type_and_reparse_points() {
	for windows in [false, true] {
		file := contracts.CacheEntry{
			regular: true
			links:   1
			windows: windows
			owner:   true
			mode:    0o600
		}
		assert contracts.cache_entry_allowed(file, false, false)
		assert !contracts.cache_entry_allowed(file, true, false)
		assert !contracts.cache_entry_allowed(file, false, true)
		assert !contracts.cache_entry_allowed(contracts.CacheEntry{ ...file, links: 0 }, false, false)
		assert !contracts.cache_entry_allowed(contracts.CacheEntry{ ...file, links: 2 }, false, false)
		assert !contracts.cache_entry_allowed(contracts.CacheEntry{ ...file, reparse: true }, false, false)
		assert contracts.cache_entry_allowed(contracts.CacheEntry{ ...file, owner: false }, false, false) == windows
	}
	missing := contracts.CacheEntry{ missing: true }
	assert contracts.cache_entry_allowed(missing, false, false)
	assert !contracts.cache_entry_allowed(missing, true, true)
	assert !contracts.cache_entry_allowed(contracts.CacheEntry{ ...missing, reparse: true }, true, false)
	for mode in 0 .. 0o100 {
		dir := contracts.CacheEntry{
			owner:     true
			mode:      u32(0o700 + mode)
			directory: true
		}
		assert contracts.cache_entry_allowed(dir, true, true) == (mode & 0o022 == 0)
		assert contracts.cache_entry_allowed(dir, true, false) == (mode == 0)
	}
}

fn test_login_and_storage_have_distinct_size_limits() {
	for size in [u64(0), 1, 65536, 65537, 131072, 131073, max_u64] {
		assert contracts.session_size_allowed(size, false) == (size >= 1 && size <= 65536)
		assert contracts.session_size_allowed(size, true) == (size >= 1 && size <= 131072)
	}
}

fn test_policy_rejects_collapsed_fields_before_broker_review() ! {
	path := os.join_path(os.temp_dir(), 'hs-policy-' + rand.uuid_v4())
	defer { os.rm(path) or {} }
	for body in ['{"extensions":{},"extensions":{}}',
		'{"worker":{"retry":{"maxRetries":8,"maxRetries":2}}}',
		'{"worker":{"retry":{"maxRetries":8,"max\\u0052etries":2}}}',
		'{"steps":[{"role":{"value":1},"role":{}}]}'] {
		os.write_file(path, body)!
		if _ := read_policy_object(path) {
			assert false
		} else {
			assert err.msg() == 'Duplicate policy field'
		}
	}
	os.write_file(path, '{"description":"a:b \\"ok\\"","steps":[{"role":"a"},{"role":"b"}]}')!
	assert read_policy_object(path)!.len == 2
}
