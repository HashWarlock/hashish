module roomfiles

import hashish.internal.model { parse_json, sha, str_field }
import hashish.internal.contracts
import hashish.internal.nativefs
import json2
import os
import rand
import time

struct ServerProbe {
mut:
	use_machine   bool
	replace_files bool
	extra         bool
	deny          string
	revoked       string
	generation    i64 = 1
	checks        int
	at            int
	access        int
	moved         bool
}

fn server_at(root string, mut probe ServerProbe, relay string) !FileServer {
	id := sha('reader')
	ws := open(Scope{
		root:      root
		principal: id
		product:   'billing'
		room:      rand.uuid_v4()
		provider:  'demo'
		model_id:  'review'
		mounts:    {
			'docs': root
		}
	}, fn [mut probe] (r Request) Grant {
		probe.access++
		return Grant{
			member:        probe.deny != 'member'
			read:          probe.deny != 'read'
			home:          '/review'
			attachments:   if probe.deny == 'uploads' { '' } else { '/review/uploads' }
			use_machine:   probe.use_machine && !(probe.deny == 'discovery' && r.action == 'list')
			replace_files: probe.replace_files
			folders:       if probe.moved {
				['/next']
			} else if probe.extra {
				['/review', '/next']
			} else if probe.deny == 'folders' {
				[]string{}
			} else {
				['/review']
			}
			generation:    if probe.deny == 'rotated' { 2 } else { 1 }
			expires_ms:    time.now().unix_milli() + 60000
		}
	}, fn (a string, b string, c json2.Any) !json2.Any {
		return error(unavailable)
	})!
	return file_server(ws, fn [mut probe, id] (key string) FileSession {
		probe.checks++
		return FileSession{
			person:     probe.deny != 'robot'
			principal:  if probe.deny == 'alien' { sha('alien') } else { id }
			member:     key in [sha('one'), sha('two')] && key != probe.revoked
				&& (probe.at == 0 || probe.checks < probe.at)
			generation: probe.generation
			expires_ms: time.now().unix_milli() + if probe.deny == 'expires' { -1 } else { 60000 }
		}
	}, relay)!
}

fn server_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-server-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	os.mkdir(os.join_path(root, 'review'), mode: 0o700)!
	os.write_file(os.join_path(root, 'review', 'a.txt'), '0123456789')!
	os.write_file(os.join_path(root, 'review', 'p.html'), '<p>hi</p>')!
	os.write_file(os.join_path(root, 'outside.txt'), 'private')!
	return root
}

fn test_chord_headers_ranges_and_pulls() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfiles/pi-server.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data['cases']!.as_array().len == 46
	rows := data['rows']!.as_array()
	assert rows.len == 34
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &ServerProbe{}
	s := server_at(root, mut probe, '')!
	for val in rows {
		row := val.as_map()
		name := str_field(row, 'name')
		header := str_field(row, 'header')
		size := row['size']!.i64()
		page := row['page']!.bool()
		address := s.address(if page { 'page' } else { 'download' }, 'docs', '/review/' + name)!
		assert address.replace(s.workspace.scope.room, 'room') == str_field(row, 'address'), name
		span := interval(header, size)
		assert row['status']!.int() == span.status, header
		headers := response_headers(name, page, str_field(row, 'relay'), size, span)!
		for key, value in headers {
			if key.to_lower() in row['headers']!.as_map() {
				assert value == str_field(row['headers']!.as_map(), key.to_lower()), name + ' ' + key
			}
		}
		for expected, _ in row['headers']!.as_map() {
			assert headers.keys().any(it.to_lower() == expected)
		}
		mut count := if str_field(row, 'method') == 'HEAD' { i64(0) } else { span.length }
		mut offset := span.offset
		for entry in row['chunks']!.as_array() {
			chunk := entry.as_map()
			assert chunk['offset']!.i64() == offset
			assert chunk['length']!.int() == contracts.file_chunk(count)
			count -= chunk['length']!.int()
			offset += chunk['length']!.int()
		}
		assert count == 0
	}
	assert !disposition('a\r\n"b\\c', false).contains('\r')
}

fn test_signed_file_ranges_and_replay() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &ServerProbe{}
	s := server_at(root, mut probe, '')!
	id := sha('one')
	for invalid in ['/review', '/review/gone.html'] {
		if _ := s.download(id, 'docs', invalid, 'day') {
			assert false
		}
		if _ := s.page(id, 'docs', invalid) {
			assert false
		}
	}
	once := s.download(id, 'docs', '/review/a.txt', '')!
	path := once.all_before('?')
	assert !once.contains(id)
	assert s.serve('GET', once.replace('/a.txt?', '/b.txt?'), '', '').status == 401
	assert s.serve('GET', once.replace('/download/', '/page/'), '', '').status == 401
	assert s.serve('GET', once + '&x=1', '', '').status == 401
	assert s.serve('HEAD', once, '', '').status == 401
	assert s.serve('GET', once, id, '').status == 401
	reply := s.serve('GET', once, '', 'bytes=2-4')
	assert reply.status == 206
	assert reply.headers['Content-Range'] == 'bytes 2-4/10'
	assert reply.pull()!.bytestr() == '234'
	assert reply.pull()!.len == 0
	assert s.serve('GET', once, '', '').status == 401
	assert s.serve('GET', path, id, '').pull()!.bytestr() == '0123456789'
	assert s.serve('GET', path, id, 'bytes=20-').status == 416
	assert s.serve('HEAD', path, id, 'bytes=1-').pull()!.len == 0
	assert s.serve('PUT', path, id, '').status == 405
	for lasts in ['hour', 'day'] {
		url := s.download(id, 'docs', '/review/a.txt', lasts)!
		assert s.serve('GET', url, '', 'bytes=0-1').pull()!.bytestr() == '01'
		assert s.serve('GET', url, '', 'bytes=-3').pull()!.bytestr() == '789'
	}
	if _ := s.download(id, 'docs', '/review/a.txt', 'forever') {
		assert false
	}
	for value in ['%2F', '%2e%2e', 'a%2Etxt', '%00', '%2fother', '%zz', '%5Cfoo'] {
		assert s.serve('GET', path.replace('a.txt', value), id, '').status == 400
	}
	assert s.serve('GET', path.replace('/docs/', '/' + 'a'.repeat(201) + '/'), id, '').status == 400
	assert s.serve('GET', path.replace('a.txt', 'gone.txt'), id, '').status == 404
	assert s.serve('GET', path.replace('/review/a.txt', '/gone'), id, '').status == 403
	assert s.serve('GET', path.replace('/review/a.txt', '/outside.txt'), id, '').status == 403
	assert s.serve('GET', path, sha('bad'), '').status == 401
}

fn test_person_membership_and_sign_in_binding() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &ServerProbe{}
	s := server_at(root, mut probe, '')!
	one := sha('one')
	two := sha('two')
	for denial in ['member', 'robot', 'read', 'folders', 'alien', 'expires'] {
		probe.deny = denial
		if _ := s.download(one, 'docs', '/review/a.txt', 'once') {
			assert false, denial
		}
	}
	probe.deny = ''
	first := s.download(one, 'docs', '/review/a.txt', 'hour')!
	second := s.download(two, 'docs', '/review/a.txt', 'hour')!
	probe.revoked = one
	assert s.serve('GET', first, '', '').status == 401
	assert s.serve('GET', second, '', '').status == 200
	probe.generation++
	assert s.serve('GET', second, '', '').status == 401
	third := s.download(two, 'docs', '/review/a.txt', 'day')!
	probe.deny = 'rotated'
	assert s.serve('GET', third, '', '').status == 401
	probe.deny = ''
	expired := s.download(two, 'docs', '/review/a.txt', 'hour')!
	key := sha(expired.all_after(token_param))
	mut pool := s.tickets
	ticket := pool.rows[key]!
	pool.rows[key] = Ticket{ ...ticket, expires: ticket.issued }
	assert s.serve('GET', expired, '', '').status == 401
}

fn test_page_policy_and_attachments() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &ServerProbe{}
	id := sha('one')
	for relay in ['', 'https://relay.example:7443'] {
		s := server_at(root, mut probe, relay)!
		url := s.page(id, 'docs', '/review/p.html')!
		for _ in 0 .. 2 {
			r := s.serve('GET', url, '', '')
			assert r.status == 200
			assert r.pull()!.bytestr() == '<p>hi</p>'
			assert r.headers['Content-Type'] == 'text/html'
			assert r.headers['Content-Disposition'].starts_with('inline;')
			assert r.headers['Content-Security-Policy'].ends_with('; sandbox')
			assert ('X-Frame-Options' in r.headers) == (relay == '')
			assert r.headers['X-Content-Type-Options'] == 'nosniff'
		}
		path := url.all_before('?').replace('p.html', 'a.txt')
		assert s.serve('GET', path, id, '').status == 404
		if _ := s.page(id, 'docs', '/review/a.txt') {
			assert false
		}
		for name, mime in {
			'x.svg':    'image/svg+xml'
			'beep.wav': 'audio/wav'
			'a.txt':    'text/plain'
			'data.y':   'application/octet-stream'
		} {
			os.write_file(os.join_path(root, 'review', name), 'abc')!
			r := s.serve('GET', s.address('download', 'docs', '/review/' + name)!, id, '')
			assert r.status == 200
			assert r.headers['Content-Type'] == mime
			assert r.headers['Content-Disposition'].starts_with('attachment;')
		}
	}
	for relay in ['*', 'https://bad/a', 'http://a', 'https://a b', 'https://any; script-src *',
		'https://a\r\nX: yes', 'https://user@a', 'https://a:65536'] {
		if _ := server_at(root, mut probe, relay) {
			assert false, relay
		}
	}
}

fn test_stream_downgrade_replacement_and_late_revocation() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'outside.txt')
	os.write_file(path, 'x'.repeat(524291))!
	mut probe := &ServerProbe{ use_machine: true }
	s := server_at(root, mut probe, '')!
	id := sha('one')
	url := s.download(id, 'docs', '/outside.txt', 'hour')!
	r := s.serve('GET', url, '', '')
	copy := r
	assert r.pull()!.len == 262144
	assert copy.pull()!.len == 262144
	assert r.pull()!.bytestr() == 'xxx'
	assert copy.pull()!.len == 0
	active := s.serve('GET', url, '', '')
	assert active.pull()!.len == 262144
	probe.use_machine = false
	if _ := active.pull() {
		assert false
	}
	assert s.serve('GET', url, '', '').status == 401
	probe.use_machine = true
	late := s.serve('GET', url, '', '')
	probe.at = probe.checks + 2
	if _ := late.pull() {
		assert false
	}
	probe.at = 0
	if _ := late.pull() {
		assert false
	}
	replaced := s.serve('GET', url, '', 'bytes=1-2')
	os.rename(path, path + '.old')!
	os.write_file(path, 'z'.repeat(524291))!
	if _ := replaced.pull() {
		assert false
	}
	cancelled := s.serve('GET', url, '', '')
	cancelled.close()
	if _ := cancelled.pull() {
		assert false
	}
}

fn test_machine_hold_and_scoped_context() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true }
	s := server_at(root, mut p, '')!
	id := sha('one')
	h := s.hold(id, 'docs')!
	assert h.role()! == 'use'
	assert h.home()! == FileHome{'/review', '/review/scratch'}
	assert h.read('/outside.txt')!.text == 'private'
	assert h.show('/outside.txt').status == 'found'
	assert h.listing('/', false, false).view().count == 2
	assert h.search('/review', 'a.txt')!.entries[0].path == 'a.txt'
	assert h.complete('/review', 'a')!.entries[0].path == 'a.txt'
	p.use_machine = false
	assert h.role()! == 'read'
	if _ := h.home() {
		assert false
	}
	assert h.read('/review/a.txt')!.text == '0123456789'
	for path in ['/outside.txt', '/other.txt', '/review/../outside.txt', '/review2/a.txt'] {
		if _ := h.read(path) {
			assert false
		}
		if _ := s.download(id, 'docs', path, 'once') {
			assert false
		}
		assert h.show(path).message == 'outsideFolders'
		assert h.listing(path, false, false).view().rows.len == 0
	}
	if _ := h.search('/', 'outside') {
		assert false
	}
	if _ := h.complete('/', 'out') {
		assert false
	}
	if _ := h.nearest_folder('/review/new') {
		assert false
	}
	if _ := h.make_folder('/review/new') {
		assert false
	}
	if _ := s.upload(id, 'docs', '/review/new') {
		assert false
	}
	p.deny = 'folders'
	assert h.role()! == 'read'
	if _ := h.read('/review/a.txt') {
		assert false
	}
	p.deny = 'read'
	if _ := h.role() {
		assert false
	}
	for denial in ['read', 'member', 'robot'] {
		p.deny = denial
		if _ := s.hold(id, 'docs') {
			assert false
		}
	}
}

fn test_listing_more_refresh_and_loss_of_access() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{}
	s := server_at(root, mut p, '')!
	h := s.hold(sha('one'), 'docs')!
	review := os.join_path(root, 'review')
	for name in ['src', 'items'] { os.mkdir(os.join_path(review, name))! }
	for name in ['.gitignore', '.env', '.private', 'z.txt'] {
		os.write_file(os.join_path(review, name), '')!
	}
	l := h.listing('/review', false, false)
	assert l.view().rows.map(it.name) == ['items', 'src', '.gitignore', 'a.txt', 'p.html', 'z.txt']
	assert h.listing('/review', true, false).view().rows.map(it.name) == ['items', 'src']
	all := h.listing('/review', false, true).view()
	assert '.private' in all.rows.map(it.name)
	assert '.env' !in all.rows.map(it.name)
	for i in 0 .. 205 {
		os.write_file(os.join_path(review, 'items', 'f${i:04}'), '')!
	}
	page := h.listing('/review/items', false, false)
	assert page.view().count == 205
	assert page.view().rows.len == 200
	os.write_file(os.join_path(review, 'items', 'f9999'), '')!
	assert page.more().view().rows.len == 205
	assert page.more().view().rows.last().name == 'f0204'
	assert page.refresh().more().view().rows.last().name == 'f9999'
	assert h.listing('/review/a.txt', false, false).view().message == 'notFolder'
	missing := h.listing('/review/later', false, false)
	assert missing.view().status == 'failed'
	assert missing.view().message == 'notFound'
	assert h.show('/review/later').message == 'notFound'
	os.mkdir(os.join_path(review, 'later'))!
	os.write_file(os.join_path(review, 'later', 'b.txt'), 'b')!
	assert missing.refresh().view().rows[0].name == 'b.txt'
	assert h.show('/review/later').entry.folder
	p.moved = true
	assert page.view().rows.len == 0
	assert page.more().view().status == 'failed'
	assert page.refresh().view().rows.len == 0
	assert l.view().message == 'outsideFolders'
}

fn test_make_and_resolve_folders() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true }
	s := server_at(root, mut p, '')!
	h := s.hold(sha('one'), 'docs')!
	assert h.nearest_folder('/review/a/b/')! == ['a', 'b']
	assert h.nearest_folder('/review/new/..')!.len == 0
	assert h.make_folder('/review/a/b/')! == '/review/a/b'
	assert h.make_folder('/review/a')! == '/review/a'
	assert h.nearest_folder('/review/a/b')!.len == 0
	assert h.folder('/./review//a/b/')! == '/review/a/b'
	for name in ['C:\\x', '../../bad', '/../escape', '/review/a.txt/folder', '/review/a.txt', '/x:y',
		'/review/.env'] {
		if _ := h.nearest_folder(name) {
			assert false, name
		}
		if _ := h.make_folder(name) {
			assert false, name
		}
	}
	assert h.read('/review/a.txt')!.text == '0123456789'
}

fn test_mounted_data_and_links() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true }
	s := server_at(root, mut p, '')!
	id := sha('one')
	h := s.hold(id, 'docs')!
	// Synthetic data only. The harness's own private stores remain reserved.
	assert h.make_folder('/.pi')! == '/.pi'
	os.write_file(os.join_path(root, '.pi', 'history.txt'), 'project')!
	assert '.pi' in h.listing('/', false, false).view().rows.map(it.name)
	assert h.search('/.pi', 'history')!.entries[0].path == 'history.txt'
	assert h.complete('/.pi', 'his')!.entries[0].path == 'history.txt'
	url := s.download(id, 'docs', '/.pi/history.txt', 'once')!
	assert s.serve('GET', url, '', '').pull()!.bytestr() == 'project'
	$if !windows {
		review := os.join_path(root, 'review')
		os.symlink(os.join_path(root, '.pi'), os.join_path(root, 'linked'))!
		os.symlink('a.txt', os.join_path(review, 'alias'))!
		os.symlink('gone', os.join_path(review, 'broken'))!
		os.symlink('loop', os.join_path(review, 'loop'))!
		assert h.folder('/linked')! == '/.pi'
		assert h.show('/review/alias').entry.path == '/review/a.txt'
		assert h.complete('/review', 'alias')!.entries[0].placed == h.show('/review/a.txt').entry.path
		assert h.complete('/', 'linked')!.entries[0].placed == h.folder('/linked/')!
		assert h.complete('/review', 'broken')!.entries.len == 0
		assert h.listing('/review', false, false).view().rows.filter(it.link).map(it.name) == [
			'alias',
			'broken',
			'loop',
		]
		assert h.listing('/review', true, false).view().rows.len == 0
		assert h.read('/review/alias')!.text == '0123456789'
		signed := s.download(id, 'docs', '/review/alias', 'hour')!
		assert signed.all_before('?').ends_with('/review/a.txt')
		os.rename(os.join_path(review, 'alias'), os.join_path(review, 'old-alias'))!
		os.symlink('p.html', os.join_path(review, 'alias'))!
		assert s.serve('GET', signed, '', '').pull()!.bytestr() == '0123456789'
		assert s.page(id, 'docs', '/review/alias')!.all_before('?').ends_with('/review/p.html')
		os.rename(os.join_path(review, 'a.txt'), os.join_path(review, 'original.txt'))!
		os.symlink('p.html', os.join_path(review, 'a.txt'))!
		assert s.serve('GET', signed, '', '').status == 403
		assert h.read('/linked/history.txt')!.text == 'project'
		assert h.search('/linked', 'history')!.entries[0].path == 'history.txt'
		assert h.complete('/linked', 'his')!.entries[0].path == 'history.txt'
		assert h.listing('/linked', false, false).view().rows[0].path == '/.pi/history.txt'
		address := s.download(id, 'docs', '/linked/history.txt', 'once')!
		assert s.serve('GET', address, '', '').pull()!.bytestr() == 'project'
		assert h.nearest_folder('/linked/new/path')! == ['new', 'path']
		assert h.make_folder('/linked/new/path')! == '/.pi/new/path'
		if _ := h.nearest_folder('/review/broken/b') {
			assert false
		}
		if _ := h.folder('/review/loop') {
			assert false
		}
		os.symlink('../outside.txt', os.join_path(review, 'escape'))!
		os.symlink('../missing.txt', os.join_path(review, 'missing'))!
		os.symlink(os.dir(root), os.join_path(review, 'above'))!
		p.use_machine = false
		for file in ['escape', 'missing', 'above'] {
			path := '/review/' + file
			assert h.show(path).message == 'outsideFolders'
			if _ := h.read(path) {
				assert false
			}
			if _ := s.download(id, 'docs', path, 'once') {
				assert false
			}
			assert s.serve('GET', s.address('download', 'docs', path)!, id, '').status == 403
		}
	}
}

fn test_text_at_limit_or_download_only() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{}
	s := server_at(root, mut p, '')!
	h := s.hold(sha('one'), 'docs')!
	path := os.join_path(root, 'review', 'a.txt')
	os.write_file(path, 'x'.repeat(1048576))!
	assert h.read('/review/a.txt')!.text.len == 1048576
	for data in ['x'.repeat(1048577), 'a\x00b', '\xff'] {
		os.write_file(path, data)!
		r := h.read('/review/a.txt')!
		assert r.size == data.len
		assert r.kind == 'download' && r.text == ''
	}
}

fn test_read_only_attachment_slot_and_exclusive_upload() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{}
	s := server_at(root, mut p, '')!
	id := sha('one')
	h := s.hold(id, 'docs')!
	first := s.attach(id, 'docs', 'note.txt')!
	second := s.attach(id, 'docs', 'note.txt')!
	assert first.path != second.path
	assert first.path.starts_with('/review/uploads/')
	assert s.put(first.url.all_before('?'), id, 'x'.bytes()) == 403
	assert s.put(first.url.all_before('&slot='), '', 'x'.bytes()) == 401
	assert s.serve('GET', first.url, '', '').status == 401
	assert s.put(first.url, '', 'first'.bytes()) == 200
	assert s.put(first.url, '', 'over'.bytes()) == 401
	assert s.put(second.url, '', 'second'.bytes()) == 200
	assert h.read(first.path)!.text == 'first'
	assert h.read(second.path)!.text == 'second'
	cut := s.attach(id, 'docs', 'cut.txt')!
	p.deny = 'uploads'
	assert s.put(cut.url, '', 'drop'.bytes()) == 403
	assert h.show(cut.path).message == 'notFound'
	if _ := s.attach(id, 'docs', 'x.txt') {
		assert false
	}
	p.deny = ''
	for name in ['../out', '.env', 'a:b', '.ssh', '\\escape', ''] {
		if _ := s.attach(id, 'docs', name) {
			assert false
		}
	}
	p.use_machine = true
	put := s.upload(id, 'docs', '/review/new.txt')!
	assert s.put(put, '', 'vroom'.bytes()) == 200
	assert s.put(put.all_before('?'), id, 'overwrite'.bytes()) == 409
	assert h.read('/review/new.txt')!.text == 'vroom'
	old := s.upload(id, 'docs', '/review/later.txt')!
	p.use_machine = false
	assert s.put(old, '', 'no'.bytes()) == 403
	assert h.show('/review/later.txt').message == 'notFound'
}

fn file_timing(samples []i64) string {
	mut ns := samples.clone()
	ns.sort()
	return json2.encode({
		'warmup':  json2.Any(10)
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   ns[49]
		'p95Ns':   ns[94]
		'p99Ns':   ns[98]
	})
}

fn test_file_server_benchmark() ! {
	if os.getenv('HASHISH_FILES_SERVER_BENCH') != '1' { return }
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'review', 'data.bin'), 'x'.repeat(1048576))!
	mut p := &ServerProbe{}
	s := server_at(root, mut p, '')!
	id := sha('one')
	mut issued := []i64{}
	mut ranges := []i64{}
	mut denied := []i64{}
	for i in 0 .. 110 {
		mut clock := time.new_stopwatch()
		url := s.download(id, 'docs', '/review/data.bin', 'once')!
		a := clock.elapsed().nanoseconds()
		clock.restart()
		reply := s.serve('GET', url, '', 'bytes=524288-786431')
		got := reply.pull()!
		b := clock.elapsed().nanoseconds()
		assert reply.status == 206 && got.len == 262144 && got[0] == `x`
		assert reply.pull()!.len == 0
		clock.restart()
		replay := s.serve('GET', url, '', '')
		c := clock.elapsed().nanoseconds()
		assert replay.status == 401
		if i >= 10 {
			issued << a
			ranges << b
			denied << c
		}
	}
	println('files-issue ' + file_timing(issued))
	println('files-read ' + file_timing(ranges))
	println('files-deny ' + file_timing(denied))
}

fn test_files_5000_and_5001_real_entries() ! {
	if os.getenv('HASHISH_FILES_SERVER_LIMIT') != '1' { return }
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{}
	s := server_at(root, mut p, '')!
	h := s.hold(sha('one'), 'docs')!
	dir := os.join_path(root, 'review', 'many')
	os.mkdir(dir, mode: 0o700)!
	for i in 0 .. 5000 { os.write_file(os.join_path(dir, 'f${i}'), '')! }
	for count in [5000, 5001] {
		if count > 5000 { os.write_file(os.join_path(dir, 'f5000'), '')! }
		for server in [false, true] {
			timer := time.new_stopwatch()
			found := if server {
				h.complete('/review/many', 'f1')!
			} else {
				s.workspace.complete('docs', '/review/many', 'f1')!
			}
			elapsed := timer.elapsed().nanoseconds()
			println('Lookup server=${server} count=${count} found=${found.entries.len} partial=${found.partial} ns=${elapsed}')
			assert found.partial == (count > 5000)
			assert found.entries.len == 20
		}
	}
}

fn test_upload_replace_is_explicit_ticketed_and_notifies_affected_readers() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	id := sha('one')
	mut p := &ServerProbe{ use_machine: true }
	s := server_at(root, mut p, '')!
	h := s.hold(id, 'docs')!
	list := h.listing('/review', false, false)
	parent := h.watch('/review')!
	file := h.watch('/review/a.txt')!
	other := h.watch('/review/p.html')!
	defer {
		parent.close()
		file.close()
		other.close()
	}
	assert list.view().count == 2
	if _ := s.upload(id, 'docs', '/review/a.txt') {
		assert false
	}
	p.replace_files = true
	url := s.upload(id, 'docs', '/review/a.txt')!
	assert s.put(url.all_before('?'), id, 'direct'.bytes()) == 409
	assert s.put(url.replace('a.txt?', 'b.txt?'), '', 'other'.bytes()) == 401
	assert !file.poll()! && !parent.poll()!
	assert s.put(url, '', 'new'.bytes()) == 200
	assert s.put(url, '', 'again'.bytes()) == 401
	assert file.poll()! && !file.poll()!
	assert parent.poll()! && !other.poll()!
	assert h.read('/review/a.txt')!.text == 'new'
	assert h.show('/review/a.txt').entry.size == 3
	assert list.view().rows[0].size == 3
	assert s.put(s.upload(id, 'docs', '/review/b.txt')!, '', []) == 200
	assert s.put(s.upload(id, 'docs', '/review/c.txt')!, '', []) == 200
	assert list.view().count == 4
	assert parent.poll()! && !parent.poll()!
	assert !file.poll()!
	p.revoked = id
	if _ := parent.poll() {
		assert false
	}
	p.revoked = ''
	if _ := parent.poll() {
		assert false
	}
}

struct TransferProbe {
mut:
	calls int
}

fn test_cut_cancelled_and_revoked_streams_preserve_original() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'review')
	path := os.join_path(dir, 'a.txt')
	id := sha('one')
	mut p := &ServerProbe{ use_machine: true, replace_files: true }
	s := server_at(root, mut p, '')!
	h := s.hold(id, 'docs')!
	for reason in ['short', 'long', 'error', 'cancel', 'use', 'replace', 'rotate', 'revoke', 'hugeChunk'] {
		p.use_machine = true
		p.replace_files = true
		p.revoked = ''
		p.deny = ''
		mut probe := &TransferProbe{}
		url := s.upload(id, 'docs', '/review/a.txt')!
		watch := h.watch('/review')!
		result := s.put_stream(url, '', 6, fn [reason, h, path, mut p, mut probe] (limit int) ![]u8 {
			assert limit == 262144
			probe.calls++
			if probe.calls == 1 { return 'abc'.bytes() }
			assert os.read_file(path)! == '0123456789'
			assert h.listing('/review', false, true).view().count == 2
			match reason {
				'short' { return []u8{} }
				'long' { return 'more'.bytes() }
				'error' { return error('closed') }
				'hugeChunk' { return []u8{len: limit + 1} }
				'use' { p.use_machine = false }
				'replace' { p.replace_files = false }
				'rotate' { p.deny = 'rotated' }
				'revoke' { p.revoked = sha('one') }
				else {}
			}
			return 'def'.bytes()
		},
			cancelled: fn [mut probe, reason] () bool {
				return reason == 'cancel' && probe.calls >= 2
			}
		)
		assert probe.calls == 2
		assert result.status == if reason in ['use', 'replace', 'rotate', 'revoke'] {
			403
		} else {
			400
		}
		assert !result.committed && result.size == 0 && result.warning == ''
		assert os.read_file(path)! == '0123456789'
		assert os.ls(dir)!.len == 2
		watch.close()
	}
}

fn test_upload_bounds_and_chunked_body() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	id := sha('one')
	mut p := &ServerProbe{ use_machine: true }
	s := server_at(root, mut p, '')!
	url := s.upload(id, 'docs', '/review/b.bin')!
	limit := i64(2147483647) + 1
	assert contracts.upload_part(limit, limit - 1, 1) == 200
	assert contracts.upload_part(limit, limit, 0) == 200
	assert contracts.upload_part(-1, limit, 1) == 413
	assert contracts.upload_part(0, 0, 1) == 400
	assert contracts.upload_part(-2, 0, 0) == 400
	mut probe := &TransferProbe{}
	receive := fn [mut probe] (size int) ![]u8 {
		probe.calls++
		if probe.calls == 6 { return []u8{} }
		return []u8{len: if probe.calls < 5 { size } else { 1 }, init: u8(probe.calls)}
	}
	assert s.put_stream(url, '', limit + 1, receive).status == 413
	assert s.put_stream(url, '', -2, receive).status == 400
	assert probe.calls == 0
	result := s.put_stream(url, '', -1, receive)
	assert result.committed && result.size == 1048577 && result.status == 200
	assert probe.calls == 6
	data := os.read_bytes(os.join_path(root, 'review', 'b.bin'))!
	assert data.len == 1048577 && data[0] == 1 && data.last() == 5
	assert !component('.VROOM-UPLOAD-1234')
	$if !windows {
		long := '/review/' + 'x'.repeat(255)
		assert s.put(s.upload(id, 'docs', long)!, '', 'ok'.bytes()) == 200
	}
	for _ in 0 .. 8 {
		assert s.begin_upload()
	}
	assert s.put_stream(url, '', 0, receive).status == 429
	for _ in 0 .. 8 { s.end_upload() }
	assert s.put_stream(url, '', 0, receive).status == 401
}

fn test_upload_conflicts_do_not_destroy_replacements_or_staging_substitutes() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true, replace_files: true }
	s := server_at(root, mut p, '')!
	id := sha('one')
	dir := os.join_path(root, 'review')
	dst := os.join_path(dir, 'a.txt')
	replace := s.upload(id, 'docs', '/review/a.txt')!
	os.rename(dst, os.join_path(dir, 'original'))!
	os.write_file(dst, 'abcdefghij')!
	assert s.put(replace, '', 'wrong'.bytes()) == 409
	assert os.read_file(dst)! == 'abcdefghij'
	for action in ['create', 'swap', 'parent'] {
		$if windows {
			if action != 'create' { continue }
		}
		url := s.upload(id, 'docs', '/review/' + action)!
		result := s.put_stream(url, '', -1, fn [dir, action] (limit int) ![]u8 {
			match action {
				'create' { os.write_file(os.join_path(dir, action), 'raced')! }
				'swap' {
					temp := os.ls(dir)!.filter(it.starts_with('.vroom-upload-'))
					assert temp.len == 1
					file := os.join_path(dir, temp[0])
					os.rename(file, os.join_path(dir, 'moved-stage'))!
					os.write_file(file, 'other')!
				}
				else {
					os.rename(dir, dir + '-old')!
					os.mkdir(dir, mode: 0o700)!
				}
			}
			return []u8{}
		})
		assert result.status == 409 && !result.committed
		if action == 'create' {
			assert os.read_file(os.join_path(dir, action))! == 'raced'
		}
		if action == 'swap' {
			assert result.warning == 'cleanup'
			temp := os.ls(dir)!.filter(it.starts_with('.vroom-upload-'))
			assert temp.len == 1 && os.read_file(os.join_path(dir, temp[0]))! == 'other'
		}
		if action == 'parent' {
			assert !os.exists(os.join_path(dir, action)) && !os.exists(os.join_path(dir + '-old', action))
		}
	}
	committed := landing_result(200, 10, nativefs.Landing{ renamed: true, finished: false })
	assert committed.status == 200 && committed.committed && committed.warning == 'directorySync'
	failed := landing_result(400, 10, nativefs.Landing{ renamed: false, finished: false })
	assert failed.status == 400 && !failed.committed && failed.warning == 'cleanup'
}

fn test_transfer_roles_paths_and_utf8_attachment_names() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	id := sha('one')
	mut p := &ServerProbe{}
	s := server_at(root, mut p, '')!
	url := s.download(id, 'docs', '/review/a.txt', 'once')!
	stream := s.serve('GET', url, '', '')
	p.extra = true
	if _ := stream.pull() {
		assert false
	}
	p.extra = false
	cut := s.attach(id, 'docs', 'a.txt')!
	assert s.put_stream(cut.url, '', 0, fn [mut p] (limit int) ![]u8 {
		p.extra = true
		return []u8{}
	}).status == 403
	p.extra = false
	for name in ['文'.repeat(100) + '.png', 'a.' + 'x'.repeat(300), '🧪'.repeat(101) + '.bin'] {
		slot := s.attach(id, 'docs', name)!
		base := slot.path.all_after_last('/')
		assert base.len <= 255 && base.len >= 252
		if name.ends_with('.png') {
			assert base.ends_with('.png')
		}
		assert component(base)
	}
	for name in ['x'.repeat(260) + '/out', 'x'.repeat(260) + '.key', '.vroom-upload-a'] {
		if _ := s.attach(id, 'docs', name) {
			assert false
		}
	}
	p.deny = 'read'
	if _ := s.attach(id, 'docs', 'no.txt') {
		assert false
	}
	p.deny = ''
	p.use_machine = true
	assert s.put(s.upload(id, 'docs', '/review/missing/x')!, '', []) == 404
	assert s.put(s.address('upload', 'gone', '/a.txt')!, id, []) == 404
	assert s.serve('GET', s.address('download', 'gone', '/a.txt')!, id, '').status == 404
	$if !windows {
		os.mkdir(os.join_path(root, '.pi'), mode: 0o700)!
		os.symlink('.pi', os.join_path(root, 'linked'))!
		assert s.put(s.upload(id, 'docs', '/linked/out')!, '', 'complete'.bytes()) == 200
		assert os.read_file(os.join_path(root, '.pi', 'out'))! == 'complete'
	}
}

fn test_upload_benchmark() ! {
	if os.getenv('HASHISH_FILES_UPLOAD_BENCH') != '1' { return }
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true, replace_files: true }
	s := server_at(root, mut p, '')!
	id := sha('one')
	data := []u8{len: 1048576, init: 42}
	mut times := []i64{}
	for i in 0 .. 110 {
		url := s.upload(id, 'docs', '/review/a.txt')!
		timer := time.new_stopwatch()
		code := s.put(url, '', data)
		elapsed := timer.elapsed().nanoseconds()
		assert code == 200
		if i >= 10 { times << elapsed }
	}
	println('Upload 1MiB=' + file_timing(times))
}

fn short_body(text string) fn (int) ![]u8 {
	mut state := &TransferProbe{}
	return fn [text, mut state] (limit int) ![]u8 {
		state.calls++
		if state.calls > 1 { return []u8{} }
		return text.bytes()
	}
}

fn test_upload_panel_serializes_one_name_but_not_other_folders() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true, replace_files: true }
	h := server_at(root, mut p, '')!.hold(sha('one'), 'docs')!
	panel := h.upload_panel()!
	defer { panel.close() }
	first := panel.pick('/review', 'same.txt', 1)!
	second := panel.pick('/review', 'same.txt', 1)!
	other := panel.pick('/', 'same.txt', 1)!
	assert panel.cards()!.map(it.state) == ['sending', 'asking', 'sending']
	assert panel.send(second, short_body('b')).status == 409
	panel.replace(second)!
	assert panel.cards()!.map(it.state) == ['sending', 'checking', 'sending']
	assert panel.send(other, short_body('c')).committed
	assert panel.send(second, short_body('b')).status == 409
	assert panel.send(first, short_body('a')).committed
	assert h.read('/review/same.txt')!.text == 'a'
	assert panel.cards()!.map(it.state) == ['sending']
	assert panel.send(second, short_body('b')).committed
	assert h.read('/review/same.txt')!.text == 'b'
	assert h.read('/same.txt')!.text == 'c'
	assert panel.cards()!.len == 0
}

fn test_upload_panel_retry_requires_new_confirmation() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true }
	h := server_at(root, mut p, '')!.hold(sha('one'), 'docs')!
	panel := h.upload_panel()!
	defer { panel.close() }
	checking := panel.enqueue('/review', 'pending', 1)!
	assert panel.cards()![0].state == 'checking'
	panel.cancel(checking)
	if _ := panel.check(checking) {
		assert false
	}
	assert panel.cards()!.len == 0
	id := panel.pick('/review', 'a.txt', 4)!
	assert panel.cards()![0].state == 'asking'
	if _ := panel.replace(id) {
		assert false
	}
	p.replace_files = true
	panel.replace(id)!
	assert panel.send(id, short_body('cut')).status == 400
	assert panel.cards()![0].state == 'failed'
	panel.retry(id)!
	assert panel.cards()![0].state == 'asking'
	panel.cancel(id)
	assert panel.cards()!.len == 0
	assert h.read('/review/a.txt')!.text == '0123456789'
	late := panel.pick('/review', 'late', 5)!
	os.write_file(os.join_path(root, 'review', 'late'), 'before')!
	assert panel.send(late, short_body('after')).status == 409
	assert panel.cards()![0].state == 'asking'
	assert h.read('/review/late')!.text == 'before'
	panel.replace(late)!
	assert panel.send(late, short_body('after')).committed
	assert h.read('/review/late')!.text == 'after'
	$if !windows {
		os.symlink('gone', os.join_path(root, 'review', 'dangling'))!
		id2 := panel.pick('/review', 'dangling', 2)!
		assert panel.cards()![0].state == 'asking'
		panel.cancel(id2)
		assert !os.exists(os.join_path(root, 'review', 'gone'))
	}
}

fn test_close_or_cancel_panel_stops_readers_and_discards_staged_bytes() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true, replace_files: true }
	h := server_at(root, mut p, '')!.hold(sha('one'), 'docs')!
	for action in ['cancel', 'close'] {
		panel := h.upload_panel()!
		id := panel.pick('/review', 'first', 6)!
		next := panel.pick('/review', 'second', 6)!
		mut probe := &TransferProbe{}
		out := panel.send(id, fn [panel, action, id, mut probe] (limit int) ![]u8 {
			probe.calls++
			if probe.calls == 1 { return 'abc'.bytes() }
			assert panel.cards()![0].sent == 3
			if action == 'cancel' { panel.cancel(id) } else { panel.close() }
			return 'def'.bytes()
		})
		assert !out.committed && out.status == 400
		assert h.show('/review/first').message == 'notFound'
		if action == 'cancel' {
			assert panel.cards()!.map(it.id) == [next]
			panel.cancel(next)
			panel.close()
		}
		if _ := panel.cards() {
			assert false
		}
		assert !panel.send(next, short_body('ignore')).committed
	}
	reader := h.upload_panel()!
	p.use_machine = false
	if _ := reader.pick('/review', 'forbidden', 0) {
		assert false
	}
	if _ := h.upload_panel() {
		assert false
	}
	assert os.ls(os.join_path(root, 'review'))!.len == 2
}

fn test_nested_put_cannot_race_a_second_replacement_ticket() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &ServerProbe{ use_machine: true, replace_files: true }
	s := server_at(root, mut p, '')!
	id := sha('one')
	first := s.upload(id, 'docs', '/review/a.txt')!
	second := s.upload(id, 'docs', '/review/a.txt')!
	third := s.upload(id, 'docs', '/review/a.txt')!
	outcome := s.put_stream(first, '', 0, fn [s, second] (limit int) ![]u8 {
		assert s.put(second, '', 'other'.bytes()) == 409
		return []u8{}
	})
	assert outcome.committed
	assert s.put(third, '', 'stale'.bytes()) == 409
	assert os.read_file(os.join_path(root, 'review', 'a.txt'))! == ''
}

fn test_file_drag_names_match_pi_and_download_only_on_demand() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/roomfiles/pi-file-drag.json').to_string())!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	rows := data['names']!.as_array()
	assert rows.len == 3
	for item in rows {
		row := item.as_map()
		assert machine_path(str_field(row, 'path'))!.drag_name(str_field(row, 'label')) == str_field(row, 'name')
	}
	assert machine_path('\\\\host\\share\\dir\\notice.txt')!.drag_name('file') == 'notice.txt'
	assert machine_path('/')!.drag_name('file') == ''
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &ServerProbe{}
	s := server_at(root, mut probe, '')!
	id := sha('one')
	h := s.hold(id, 'docs')!
	before := probe.checks
	drag := h.drag('/review/a.txt', 'title')!
	assert drag.name == 'a.txt' && drag.str() == 'a.txt'
	assert s.tickets.rows.len == 0 && probe.checks == before
	if _ := h.drag('/review', 'review/') { assert false }
	if _ := h.drag('/review/../outside.txt', 'a.txt') { assert false }
	if _ := h.drag('/review', 'mislabelled')!.download() { assert false }
	if _ := h.drag('/outside.txt', 'outside.txt')!.download() { assert false }
	assert s.tickets.rows.len == 0
	link := drag.download()!
	assert link.starts_with('/x/pi.files/download/') && !link.contains(id)
	assert s.serve('GET', link, '', '').pull()!.bytestr() == '0123456789'
	assert s.serve('GET', link, '', '').status == 401
	link2 := drag.download()!
	assert link2 != link
	probe.revoked = id
	if _ := drag.download() { assert false }
	assert s.serve('GET', link2, '', '').status != 200
	probe.revoked = ''
	probe.generation = 2
	if _ := drag.download() { assert false }
	probe.generation = 1
	probe.extra = true
	if _ := drag.download() { assert false }
	probe.extra = false
	probe.use_machine = true
	if _ := drag.download() { assert false }
}

fn test_signed_in_file_suggestions_across_places_and_revocation() ! {
	root := server_root()!
	defer { os.rmdir_all(root) or {} }
	for name in ['My Notes', 'src'] {
		os.mkdir(os.join_path(root, 'review', name), mode: 0o700)!
	}
	os.write_file(os.join_path(root, 'review', 'src', 'app.v'), 'code')!
	mut p := &ServerProbe{use_machine: true}
	id := sha('one')
	h := server_at(root, mut p, '')!.hold(id, 'docs')!
	checks := p.checks
	access := p.access
	for path in ['../', '~/', '/', 'src/a', 'C:\\work\\'] {
		assert h.suggest_files(path, other: true)!.items.len == 0
	}
	assert checks == p.checks && access == p.access
	here := h.suggest_files('app.v')!.items
	assert here.len == 1 && here[0].label == 'src/app.v'
	assert here[0].key == 'docs /review/src/app.v'
	away := h.suggest_files('app.v', folder: '/review/src', other: true, hint: 'Design')!.items
	assert away.len == 1 && away[0].label == '~/src/app.v' && away[0].hint == 'Design'
	assert away[0].key == here[0].key
	assert away[0].subject.open_mention(away[0].label, 'Design')!.key == here[0].key
	entries := h.suggest_files('./', mention_folder: 'Use folder')!.items
	assert entries.len == 5
	assert entries.last().score == entries.len && entries.last().hint == 'Use folder'
	assert entries.filter(it.label == 'My Notes/')[0].continuation == ''
	assert entries.filter(it.label == 'src/')[0].continuation == './src/'
	found := h.suggest_files('src/a')!.items
	assert found.len == 2 && found[0].key == here[0].key && found.last().score == 0
	assert h.suggest_files('./missing/')!.items.len == 0
	assert h.suggest_files('./a.txt/')!.items.len == 0
	if _ := h.suggest_files('./../.git/') { assert false }
	if _ := h.suggest_files('a', folder: '/ungranted', other: true) { assert false }
	if _ := h.suggest_files('a', cancelled: fn () bool { return true }) { assert false }
	$if !windows {
		os.symlink('src', os.join_path(root, 'review', 'alias'))!
		os.symlink('src/app.v', os.join_path(root, 'review', 'linked'))!
		alias := h.suggest_files('alias/a')!.items
		assert alias[0].key == here[0].key && alias[0].typed == 'alias/app.v'
		linked := h.suggest_files('./link')!.items
		assert linked[0].key == here[0].key && linked[0].label == 'linked'
	}
	// Keep Use on the machine hold but revoke it on individual list calls.
	p.deny = 'discovery'
	if _ := h.suggest_files('app') { assert false }
	if _ := h.suggest_files('./') { assert false }
	assert h.read('/review/a.txt')!.text == '0123456789'
	p.deny = 'rotated'
	if _ := h.suggest_files('./missing/') { assert false }
	p.deny = ''
	p.moved = true
	if _ := h.suggest_files('app') { assert false }
	p.moved = false
	p.use_machine = false
	if _ := h.suggest_files('app') { assert false }
	read_hold := h.server.hold(id, 'docs')!
	assert read_hold.read('/review/a.txt')!.text == '0123456789'
	if _ := read_hold.suggest_files('app') { assert false }
	p.use_machine = true
	if _ := read_hold.suggest_files('app') { assert false }
	// Revoke the reader between the first check and release of a confirmed miss.
	p.at = p.checks + 4
	if _ := h.suggest_files('./missing/') { assert false }
	p.at = 0
	p.revoked = id
	if _ := h.suggest_files('app') { assert false }
}
