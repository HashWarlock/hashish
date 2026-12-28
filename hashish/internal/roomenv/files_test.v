module roomenv

import os
import rand
import time
import json2

fn temporary_workspace() !Environment {
	root := os.join_path(os.temp_dir(), 'vroom-file-test-' + rand.uuid_v4())
	os.mkdir_all(root)!
	return select_machine(Selection{
		root:      root
		machine:   'this-device'
		product:   'inventory'
		principal: 'sha256:' + 'a'.repeat(64)
		room:      '00000000-0000-0000-0000-000000000015'
	}, fn (_ Request) Grant {
		return Grant{
			member:     true
			live:       true
			machine:    true
			work:       true
			approved:   true
			generation: 11
			expires_ms: 4102444800000
		}
	})!
}

fn test_binary_round_trip_text_lines_and_durability_calls() ! {
	env := temporary_workspace()!
	defer { os.rmdir_all(env.directory) or {} }
	temp := env.create_temp_file('document-', '.txt')!
	assert env.file_info(temp)!.size == 0
	env.append_file(temp, '\xef\xbb\xbfa\n\nb'.bytes())!
	env.flush(temp, false)!
	env.flush(os.dir(temp), true)!
	assert env.read_lines(temp, 50)! == ['a', '', 'b']
	assert env.read_lines(temp, 1)! == ['a']
	mut lines := env.open_lines(temp)!
	assert lines.next()! == TextLine{'a', true, false}
	assert lines.next()! == TextLine{'', true, false}
	assert lines.next()! == TextLine{'b', false, false}
	assert lines.next()!.done
	lines.close()
	if _ := lines.next() {
		assert false
	} else {
		assert err.msg() == invalid
	}
	env.truncate_file(temp, 4)!
	env.truncate_file(temp, 7)!
	assert env.read_binary(temp)! == [u8(0xef), 0xbb, 0xbf, 0x61, 0, 0, 0]
	if _ := env.truncate_file(temp, -1) {
		assert false
	} else {
		assert err.msg() == invalid
	}
	if _ := env.truncate_file(temp, 16777217) {
		assert false
	} else {
		assert err.msg() == invalid
	}
	if _ := env.flush(temp, true) {
		assert false
	} else {
		assert err.msg() == 'not_directory'
	}
	if _ := env.flush('.', false) {
		assert false
	} else {
		assert err.msg() == 'is_directory'
	}
	assert env.read_binary(temp)!.len == 7
	env.remove(os.dir(temp), true)!
	assert !env.exists(temp)!
}

fn test_relative_requests_have_one_separator_and_native_paths_round_trip() ! {
	env := temporary_workspace()!
	defer { os.rmdir_all(env.directory) or {} }
	native := os.join_path(env.directory, 'one', 'two', 'report')
	assert env.absolute('one/two/report')! == native
	env.write_file('one/two/report', 'saved'.bytes())!
	assert env.read_text(native)! == 'saved'
	for alias in ['one\\two/report', 'one/two\\report', 'one\\two\\report'] {
		if _ := env.read_text(alias) {
			assert false, alias
		} else {
			assert err.msg() == invalid
		}
	}
}

fn test_reject_paths_before_open_and_record_use_after_close() ! {
	env := temporary_workspace()!
	defer { os.rmdir_all(env.directory) or {} }
	for name in ['../outside', 'dir/../file', 'a\\b', 'a:b', 'x//y', 'x.', 'x ', 'x\x00y'] {
		if _ := env.absolute(name) {
			assert false, name
		} else {
			assert err.msg() == invalid
		}
	}
	if _ := env.create_temp_dir('../') {
		assert false
	} else {
		assert err.msg() == invalid
	}
	if _ := env.create_temp_file('x', '/path') {
		assert false
	} else {
		assert err.msg() == invalid
	}
	if _ := env.remove('.', true) {
		assert false
	} else {
		assert err.msg() == invalid
	}
	env.write_file('data', 'hello'.bytes())!
	mut r := env.open_binary('data', true)!
	env.rename_file('data', 'kept')!
	env.write_file('data', 'other'.bytes())!
	assert r.read(0, 8, false)!.bytestr() == 'hello'
	assert r.read(9007199254740991, 9007199254740991, false)!.len == 0
	if _ := r.read(-1, 1, false) {
		assert false
	} else {
		assert err.msg() == invalid
	}
	r.close()
	r.close()
	if _ := r.read(0, 1, true) {
		assert false
	} else {
		assert err.msg() == 'aborted'
	}
	if _ := r.info() {
		assert false
	} else {
		assert err.msg() == invalid
	}
}

fn test_watcher_reports_equal_size_content_edit_and_disappearing_directory() ! {
	env := temporary_workspace()!
	defer { os.rmdir_all(env.directory) or {} }
	env.write_file('folder/a', 'abcd'.bytes())!
	mut watcher := env.watch([Target{ path: 'folder', recursive: true, hidden: true }], 16)!
	assert watcher.poll().kind == ''
	os.write_file(env.absolute('folder/a')!, 'dcba')!
	assert env.absolute('folder/a')! in watcher.poll().paths
	env.write_file('folder/.hidden', 'private'.bytes())!
	assert env.absolute('folder/.hidden')! !in watcher.poll().paths
	env.remove('folder', true)!
	assert env.absolute('folder')! in watcher.poll().paths
	watcher.stop()
	assert watcher.poll().kind == ''
}

fn test_decoder_respects_stream_boundaries_and_bom() {
	mut first := Decoder{}
	mut second := Decoder{}
	assert first.push('\xef', false) == ''
	assert first.push('\xbb\xbfx\xe2', false) == 'x'
	assert second.push('\xc3', false) == ''
	assert first.push('\x82\xac\xef\xbb\xbf', false) == '€\ufeff'
	assert second.push('\xa9', true) == 'é'
	assert first.push('\xe2\x82', true) == '\ufffd'
	mut malformed := Decoder{}
	assert malformed.push('\xed\xa0\x80', true) == '\ufffd\ufffd\ufffd'
}

fn test_environment_cost_samples() ! {
	env := temporary_workspace()!
	defer { os.rmdir_all(env.directory) or {} }
	for i in 0 .. 128 {
		env.write_file('data/${i}.txt', ('inventory\n'.repeat(128)).bytes())!
	}
	mut w := env.watch([Target{ path: 'data', recursive: true }], 10)!
	defer { w.stop() }
	mut samples := [][]i64{}
	for i in 0 .. 33 {
		mut timer := time.new_stopwatch()
		mut reader := env.open_binary('data/0.txt', false)!
		scan := reader.scan_lines(32, 96)!
		reader.close()
		a := timer.elapsed().nanoseconds()
		timer.restart()
		listing := env.list_files('data', ListOptions{})!
		b := timer.elapsed().nanoseconds()
		timer.restart()
		change := w.poll()
		cost := timer.elapsed().nanoseconds()
		assert scan.newlines == 128 && scan.selected_bytes == 639
		assert listing.entries.len == 128 && !listing.truncated && change.kind == ''
		if i >= 3 { samples << [a, b, cost] }
	}
	println(json2.encode(samples))
}
