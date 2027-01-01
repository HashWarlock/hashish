module roomfiles

import hashish.internal.model { parse_json, sha, str_field }
import hashish.internal.contracts
import json2
import os
import rand
import time

struct ServerProbe {
mut:
	use_machine bool
	deny        string
	revoked     string
	generation  i64 = 1
	checks      int
	at          int
	access      int
	moved       bool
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
			member:      probe.deny != 'member'
			read:        probe.deny != 'read'
			home:        '/review'
			attachments: if probe.deny == 'uploads' { '' } else { '/review/uploads' }
			use_machine: probe.use_machine
			folders:     if probe.moved {
				['/next']
			} else if probe.deny == 'folders' {
				[]string{}
			} else {
				['/review']
			}
			generation:  if probe.deny == 'rotated' { 2 } else { 1 }
			expires_ms:  time.now().unix_milli() + 60000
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
