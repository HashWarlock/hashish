module nativefs

import os
import rand

fn test_range_reads_use_the_checked_file_and_byte_offset() ! {
	root := os.join_path(os.temp_dir(), 'hs-range-' + rand.uuid_v4())
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'sample')
	os.write_file(path, 'zero\x00tail')!
	parts := ['sample']
	before := prefix_under(root, parts, 4)!
	assert before.data == 'zero'.bytes()
	assert before.file.size == 9
	assert range_under(root, parts, before.file, 0, 4)! == 'zero'.bytes()
	assert range_under(root, parts, before.file, 4, 2)! == [u8(0), `t`]
	assert range_under(root, parts, before.file, 5, 4)! == 'tail'.bytes()
	$if windows {
		handle := local_handle(path, false)!
		defer { C.CloseHandle(handle) }
		// A read-only seek past EOF must preserve the high word. Truncation
		// would return the byte at offset 7 instead of reaching EOF.
		seek_local(handle, (i64(1) << 32) + 7)!
		mut value := u8(0)
		mut got := u32(0)
		assert C.ReadFile(handle, &value, 1, voidptr(&got), unsafe { nil })
		assert got == 0
		seek_local(handle, 7)!
		assert C.ReadFile(handle, &value, 1, voidptr(&got), unsafe { nil })
		assert got == 1 && value == `i`
	}
	assert os.file_size(path) == 9
}

fn test_range_reads_refuse_invalid_offsets_and_stale_selections() ! {
	root := os.join_path(os.temp_dir(), 'hs-stale-range-' + rand.uuid_v4())
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'sample')
	os.write_file(path, '123456789')!
	parts := ['sample']
	before := prefix_under(root, parts, 0)!
	for offset in [i64(-1), 9, i64(1) << 32, max_i64] {
		if _ := range_under(root, parts, before.file, offset, 1) {
			assert false
		} else {
			assert err.msg() == 'Unavailable file'
		}
	}
	if _ := range_under(root, parts, before.file, 8, 2) {
		assert false
	} else {
		assert err.msg() == 'Unavailable file'
	}
	os.write_file(path, 'different length')!
	if _ := range_under(root, parts, before.file, 5, 4) {
		assert false
	} else {
		assert err.msg() == 'Unavailable file'
	}
}
