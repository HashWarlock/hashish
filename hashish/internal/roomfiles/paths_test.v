module roomfiles

import hashish.internal.contracts
import hashish.internal.model { parse_json, sha, str_field }
import hashish.internal.nativefs
import json2
import os
import rand

fn path_fixture(row map[string]json2.Any, key string) []string {
	value := row[key] or { return []string{} }
	return value.as_array().map(it.str())
}

fn path_result(op string, args []string) ![]string {
	match op {
		'typed', 'isFullPath' { return [(path_root(args[0]) > 0).str()] }
		'placed' { return [placed_path(args[0]).str()] }
		'pathParts' {
			p := machine_path(args[0])!
			return [if p.root == '/' { 'posix' } else { 'windows' }]
		}
		'appendedPath' { return [appended_path(args[0], args[1])!] }
		'fileUrlPath' { return [file_url_path(args[0])!] }
		'fromHome' { return [machine_path(args[0])!.from_home(machine_path(args[1])!)!] }
		'lastName' { return [last_name(args[0])] }
		'lastSeparator' { return [last_separator(args[0], args[1]).str()] }
		'normalPath' { return [machine_path(args[0])!.path()] }
		'parentPath' { return [machine_path(args[0])!.parent()] }
		'pathBelow' { return machine_path(args[1])!.below(machine_path(args[0])!)! }
		'pathSegments' { return machine_path(args[0])!.segments() }
		'resolvedPath' { return [resolved_path(args[0], args[1])!] }
		'segmentsPath' { return [segments_path(args)!] }
		'tool' { return [tool_path(args[0], args[1])!] }
		'pane.parse', 'spot.parse' {
			p := parse_spot(args, op == 'pane.parse')!
			return [p.conversation, p.machine, p.path]
		}
		'pane.format', 'spot.format' {
			value := FileSpot{args[0], args[1], args[2]}
			return value.segments(op == 'pane.format')!
		}
		else { return error('missing check for ' + op) }
	}
}

fn test_wire_path_and_publication_results_match_pi() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfiles/pi-transfers.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := data['cases']!.as_map()
	for name, count in {
		'upload':      13
		'attachments': 6
		'transfer':    4
		'spot':        11
		'full-paths':  19
	} {
		assert cases[name]!.as_array().len == count
	}
	root := os.join_path(os.temp_dir(), 'vroom-paths-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	ws := open(Scope{
		root:      root
		principal: sha('reader')
		room:      room
		product:   'billing'
		provider:  'demo'
		model_id:  'review'
		mounts:    {
			'docs': root
		}
	}, fn (r Request) Grant { return Grant{} }, fn (a string, b string, c json2.Any) !json2.Any {
		return error(unavailable)
	})!
	s := file_server(ws, fn (id string) FileSession { return FileSession{} }, '')!
	rows := data['rows']!.as_array()
	assert rows.len == 226
	for val in rows {
		row := val.as_map()
		op := str_field(row, 'op')
		args := path_fixture(row, 'args')
		valid := row['valid']!.bool()
		expected := path_fixture(row, 'values')
		if op == 'link' {
			spot := FileSpot{ machine: 'docs', path: args[0] }
			link := s.pane_link(spot)!
			assert link.replace(room, 'room') == expected[0], args.str()
			assert s.parse_pane_link(link)! == spot
			continue
		}
		if op == 'address' {
			address := s.transfer_address(args[0], 'docs', args[1])!
			assert address.replace(room, 'room') == expected[0], args.str()
			if args[0] == 'upload' {
				assert s.put(address, '', []) == 401
			} else {
				assert s.serve('GET', address, '', '').status == 401
			}
			continue
		}
		got := path_result(op, args) or {
			assert !valid, op + args.str()
			continue
		}
		assert valid && got == expected, op + args.str() + ' got ' + got.str() + ' expected ' + expected.str()
	}
	for value in data['names']!.as_array() {
		row := value.as_map()
		assert attached_name(str_field(row, 'name'), str_field(row, 'prefix'))! == str_field(row, 'result')
	}
	for value in data['reach']!.as_array() {
		row := value.as_map()
		same := path_fixture(row, 'previous') == path_fixture(row, 'current')
		assert contracts.transfer_reach(row['before']!.bool(), row['after']!.bool(), same) == row['same']!.bool()
	}
	for value in data['outcomes']!.as_array() {
		row := value.as_map()
		failure := str_field(row, 'fail')
		status := match failure {
			'cut', 'remove' { 400 }
			'lost' { 403 }
			'flushFile' { 500 }
			else { 200 }
		}
		result := landing_result(status, 3, nativefs.Landing{
			renamed:  status == 200 && failure != 'renameFile'
			finished: failure !in ['remove', 'flushDir']
		})
		assert result.committed == row['committed']!.bool()
		assert result.warning == str_field(row, 'warning')
		assert (result.status == 200) == result.committed
	}
}

fn test_link_normalization_is_not_a_host_grant() ! {
	assert segments_path(['%255C'])! == '/%5C'
	assert segments_path(['%5C'])! == '/\\'
	for malformed in [['..'], ['a/b'], ['a%2Fb'], ['100%'], ['%5c'], ['C:', 'a%5Cb'], ['.'], ['\x00']] {
		if _ := segments_path(malformed) {
			assert false
		}
	}
	assert !placed_path('\\\\?\\C:\\path')
	assert !placed_path('\\\\..\\share\\')
	assert last_separator('写真/a', '/') == '写真'.len
	for wire in ['C:\\Users\\Anna', '\\\\server\\share\\file.txt', '/a\\b', '/review/.env'] {
		assert segments_path(machine_path(wire)!.segments())! == wire
		if _ := parts(wire) {
			assert false
		}
	}
}

fn mention_path_result(op string, args []string) ![]string {
	match op {
		'subject', 'open', 'scope', 'key' {
			spot := FileSpot{ machine: args[0], path: args[1] }
			if op == 'subject' { return [spot.mention_subject().str()] }
			label := if op == 'key' { '' } else { args[2] }
			workspace := if op == 'scope' { args[3] } else { '' }
			at := spot.open_mention(label, workspace)!
			if op == 'key' { return [at.key] }
			if op == 'scope' {
				scope := at.scope or { return []string{} }
				return [scope.workspace, scope.machine, scope.folder]
			}
			mut result := [at.pane, at.pending.str()]
			result << at.segments
			return result
		}
		'filePath' { return [appended_path(args[0], args[1])!] }
		'isPathQuery' { return [file_path_query(args[0]).str()] }
		'pathStep' {
			step := file_path_step(args[0], args[1], args[2])!
			return [step.folder, step.prefix, step.typed]
		}
		'pathLabel' { return [machine_path(args[0])!.label(args[1], args[2])] }
		'stepLabel' { return [machine_path(args[0])!.step_label(args[1], args[2], args[3])] }
		else { return error('missing check for ' + op) }
	}
}

fn test_file_navigation_replays_pinned_file_open_cases() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfiles/pi-file-open.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data['cases']!.as_array().len == 16
	rows := data['rows']!.as_array()
	assert rows.len == 99
	for i, item in rows {
		row := item.as_map()
		op := str_field(row, 'op')
		args := path_fixture(row, 'args')
		result := mention_path_result(op, args)!
		assert result == path_fixture(row, 'values'), 'file-open row ' + i.str() + ' ' + op
	}
}

fn test_file_navigation_rejects_ambiguous_destinations_and_bounds_queries() ! {
	for spot in [
		FileSpot{'1', 'docs', '/home'},
		FileSpot{'', 'docs', '/a/../home'},
		FileSpot{'', 'docs', '/C:/home'},
		FileSpot{'', 'docs', '/a\x00b'},
		FileSpot{'', 'a\u00a0b', '/home'},
		FileSpot{'', 'a\uFEFFb', '/home'},
		FileSpot{'', 'a'.repeat(201), '/home'},
		FileSpot{'', '123', '/home'},
	] {
		if _ := spot.open_mention('safe/', 'shared') { assert false }
	}
	spot := FileSpot{'', 'docs', '/team/📄 %.txt'}
	file := spot.open_mention('unrelated.txt', 'shared')!
	assert parse_spot(file.segments, false)! == spot
	assert file.pending
	assert file.scope == none
	assert spot.open_mention('folder/', '')!.scope == none
	assert !file_path_query('/' + 'a'.repeat(4096))
	for query in ['a'.repeat(4097), 'a/\x00', [u8(0xff)].bytestr()] {
		if _ := file_path_step(query, '/home', '/work') { assert false }
	}
	assert file_path_step('📦/收', '/home', '/work')! == FilePathStep{'/work/📦', '收', '📦/'}
	assert contracts.file_step_cut(4096, 4095) == 4096
	assert contracts.file_step_cut(0, 0) == -1
	assert contracts.file_step_cut(1, -2) == -1
	assert contracts.file_open_mode(false, true, true) == 0
	assert contracts.file_open_mode(true, false, false) == 0
	assert !contracts.file_open_scope(3, true)
}
