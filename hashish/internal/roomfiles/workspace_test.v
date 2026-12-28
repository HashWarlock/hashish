module roomfiles

import encoding.base64
import hashish.internal.durable
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os
import rand
import time

struct Probe {
mut:
	use_machine bool
	deny        string
	checks      int
	at          int
	sends       int
	receiver    string
	packet      string
}

fn new_root() !string {
	root := os.join_path(os.temp_dir(), 'hs-workspace-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	for machine in ['build', 'docs'] {
		os.mkdir(os.join_path(root, machine))!
	}
	return root
}

fn scope(root string) Scope {
	return Scope{
		root:      root
		room:      rand.uuid_v4()
		product:   'billing'
		principal: sha('reader')
		provider:  'demo'
		model_id:  'vision'
		vision:    true
		mounts:    {
			'build': os.join_path(root, 'build')
			'docs':  os.join_path(root, 'docs')
		}
	}
}

fn host(s Scope, mut p Probe) !Workspace {
	return open(s, fn [mut p] (r Request) Grant {
		p.checks++
		deny := if p.checks >= p.at { p.deny } else { '' }
		return Grant{
			generation:  if deny == 'rotate' { 2 } else { 1 }
			expires_ms:  if deny == 'expired' {
				time.now().unix_milli()
			} else {
				time.now().unix_milli() + 60000
			}
			member:      r.principal == sha('reader') && r.product == 'billing' && deny != 'member'
			use_machine: p.use_machine && deny != 'downgrade'
			read:        deny != 'read'
			folders:     if deny == 'moved' { ['/new'] } else { ['/review'] }
			work:        deny != 'work' && !(r.machine == 'docs' && deny == 'docs')
			context:     deny != 'context'
			model:       deny != 'model' && r.provider == 'demo' && r.model_id in [
				'vision',
				'image-two',
				'text',
			]
			tools:       if deny == 'tools' { 'docs' } else { 'build' }
		}
	}, fn [mut p] (provider string, id string, value json2.Any) !json2.Any {
		p.sends++
		p.receiver = provider + '/' + id
		p.packet = encode(value)
		if p.deny == 'revoke-during-call' { p.deny = 'member' }
		if p.deny == 'provider' { return error('Private receiver error') }
		return json2.Any('ok')
	})!
}

fn put(s Scope, revision int, markdown string) ! {
	mut args := {
		'id':        json2.Any(s.room)
		'requestId': rand.uuid_v4()
		'revision':  revision
	}
	if revision == 0 {
		args['action'] = 'create'
		args['title'] = 'Review'
	} else {
		args['action'] = 'put_file'
		args['path'] = 'plan/outcome.md'
		args['content'] = markdown
	}
	durable.apply(s.root, s.product, 'mapper@' + s.principal, args)!
}

fn fixture() !map[string]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfiles/pi-workspace.json').to_string()
	root := parse_json(raw)!.as_map()
	assert str_field(root, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return root
}

fn populate(s Scope, f map[string]json2.Any) ! {
	for _, mount in s.mounts {
		for item in f['dirs']!.as_array() {
			if item.str() != '/' { os.mkdir_all(os.join_path(mount, ...parts(item.str())!))! }
		}
	}
	for item in f['rows']!.as_array() {
		row := item.as_map()
		mount := s.mounts[str_field(row, 'machine')]!
		path := os.join_path(mount, ...parts(str_field(row, 'path'))!)
		body := base64.decode(str_field(row, 'base64')).bytestr().repeat(row['repeat']!.int())
		os.write_file(path, body)!
	}
}

fn test_pinned_workspace_access() ! {
	root := new_root()!
	defer { os.rmdir_all(root) or {} }
	s := scope(root)
	f := fixture()!
	populate(s, f)!
	mut p := &Probe{}
	w := host(s, mut p)!
	assert f['browse']!.as_array().len == 24
	for item in f['browse']!.as_array() {
		row := item.as_map()
		p.use_machine = str_field(row, 'kind') == 'use'
		allowed := row['allowed']!.bool()
		path := str_field(row, 'path')
		got := w.list('build', path, row['only']!.bool(), row['hidden']!.bool()) or {
			assert !allowed && err.msg() == unavailable
			continue
		}
		assert allowed
		assert got.map(it.name) == row['names']!.as_array().map(it.str())
		assert got.all(it.path == path + '/' + it.name)
	}
	assert f['reads']!.as_array().len == 34
	for item in f['reads']!.as_array() {
		row := item.as_map()
		p.use_machine = str_field(row, 'kind') == 'use'
		allowed := row['allowed']!.bool()
		result := w.read('build', str_field(row, 'path')) or {
			assert !allowed && err.msg() == unavailable
			continue
		}
		assert allowed
		expected := row['expected']!.as_map()
		assert result.kind == str_field(expected, 'kind')
		assert result.size == expected['size']!.i64()
		assert result.text == str_field(expected, 'text')
	}
	assert p.sends == 0
}

fn test_pinned_model_packets_and_current_markdown() ! {
	root := new_root()!
	defer { os.rmdir_all(root) or {} }
	s := scope(root)
	f := fixture()!
	populate(s, f)!
	mut p := &Probe{ use_machine: true }
	w := host(s, mut p)!
	put(s, 0, '')!
	put(s, 1, '# Old decision')!
	document_ref := [json2.Any({
		'path':  json2.Any('plan/outcome.md')
		'label': 'Billing'
	})]
	assert encode(w.preview(document_ref)!).contains('# Old decision')
	put(s, 2, str_field(f, 'markdown'))!
	assert !encode(w.preview(document_ref)!).contains('# Old decision')
	assert f['cases']!.as_array().len == 40
	for i, item in f['cases']!.as_array() {
		row := item.as_map()
		refs := row['refs']!.as_array()
		budget := Budget{ bytes: row['bytes']!.int(), lines: row['lines']!.int() }
		blocks := row['blocks']!.as_array()
		got := w.preview(refs, budget)!.as_map()
		assert encode(field(got, 'content')) == encode(field(row, 'blocks')), 'preview ${i}'
		mut expected := [text_block('Inspect')]
		for block in blocks { expected << block }
		packet := encode(json2.Any({
			'role':    json2.Any('user')
			'content': expected
		}))
		for id in ['vision', 'image-two'] {
			receiver := host(Scope{ ...s, model_id: id }, mut p)!
			assert receiver.send('Inspect', refs, budget)!.str() == 'ok'
			assert p.receiver == 'demo/' + id && p.packet == packet, 'send ${i}'
		}
	}
	assert p.sends == 80
}

fn reference(machine string, path string) json2.Any {
	return {
		'machine': json2.Any(machine)
		'path':    path
		'label':   'Review'
	}
}

fn blocked(w Workspace, refs []json2.Any) {
	if _ := w.send('Inspect', refs) {
		assert false, 'Unexpected message'
	} else {
		assert err.msg() == unavailable
	}
}

fn test_revocation_during_read_and_before_delivery() ! {
	root := new_root()!
	defer { os.rmdir_all(root) or {} }
	s := scope(root)
	for _, mount in s.mounts {
		os.mkdir(os.join_path(mount, 'review'))!
		os.write_file(os.join_path(mount, 'review', 'a.txt'), 'Review')!
	}
	refs := [reference('build', '/review/a.txt'), reference('docs', '/review/a.txt')]
	for denial in ['member', 'expired', 'model', 'read', 'context', 'work', 'docs', 'rotate', 'tools',
		'moved'] {
		mut p := &Probe{ deny: denial, at: 3 }
		w := host(s, mut p)!
		blocked(w, refs)
		assert p.sends == 0 && p.packet == '', denial
	}
	for denial in ['member', 'expired', 'read', 'moved', 'rotate', 'tools'] {
		mut p := &Probe{ deny: denial, at: 2 }
		w := host(s, mut p)!
		if _ := w.read('docs', '/review/a.txt') {
			assert false, denial
		}
		p.checks = 0
		if _ := w.list('docs', '/review', false, false) {
			assert false, denial
		}
	}
	mut p := &Probe{}
	w := host(s, mut p)!
	assert encode(w.preview(refs)!).contains('Review')
	p.deny = 'work'
	assert w.read('docs', '/review/a.txt')!.text == 'Review'
	blocked(w, refs)
	p.deny = 'docs'
	if _ := w.preview(refs) {
		assert false
	} else {
		assert err.msg() == unavailable
	}
	blocked(w, refs)
	p.deny = ''
	blocked(w, [reference('unknown', '/review/private')])
	blocked(w, [reference('docs', '/reviewer/private')])
	blocked(w, [json2.Any({
		'label':   json2.Any('No')
		'path':    '/review/a.txt'
		'machine': 'docs'
		'content': 'raw'
	})])
	assert p.sends == 0
	p.deny = 'provider'
	blocked(w, refs)
	assert p.sends == 1
	p.deny = 'revoke-during-call'
	blocked(w, refs)
	assert p.sends == 2 && p.deny == 'member'
	p.deny = 'downgrade'
	p.use_machine = true
	p.at = p.checks + 2
	if _ := w.list('build', '/', false, false) {
		assert false
	}
}

fn test_workspace_skips_reserved_names_links_and_untrusted_text() ! {
	root := new_root()!
	defer { os.rmdir_all(root) or {} }
	s := scope(root)
	build := s.mounts['build']!
	os.mkdir(os.join_path(build, 'review'))!
	os.write_file(os.join_path(build, 'outside.txt'), 'Outside')!
	os.write_file(os.join_path(build, 'review', 'credentials.txt'), 'password=private')!
	os.write_file(os.join_path(build, 'review', 'escaped.json'), r'{"pass\u0077ord":"private"}')!
	os.write_file(os.join_path(build, 'review', '.env'), 'Secret')!
	mut p := &Probe{}
	w := host(s, mut p)!
	for path in ['review', '/review/../outside.txt', '/review//outside.txt', '/review/.', '/review/..',
		r'/review/C:\data', '/review/aux.md', '/review/x.txt:stream', '/review/test.', '/review/.env',
		'/review/.hashstack/record', '/review/a\x00b', '/review/id.pem', '/review/.ssh/key',
		'/review/.git/config'] {
		blocked(w, [reference('build', path)])
		if _ := w.read('build', path) {
			assert false, path
		}
	}
	for name in ['credentials.txt', 'escaped.json'] {
		path := '/review/' + name
		assert w.read('build', path)!.text == ''
		blocked(w, [reference('build', path)])
	}
	$if !windows {
		os.symlink(build, os.join_path(build, 'review', 'dir'))!
		os.symlink(os.join_path(build, 'outside.txt'), os.join_path(build, 'review', 'file'))!
		for name in ['dir/outside.txt', 'file'] {
			blocked(w, [reference('build', '/review/' + name)])
		}
		if _ := w.list('build', '/review/dir', false, true) {
			assert false
		}
	}
	os.link(os.join_path(build, 'outside.txt'), os.join_path(build, 'review', 'linked.txt'))!
	blocked(w, [reference('build', '/review/linked.txt')])
	listed := w.list('build', '/review', false, true)!.map(it.name)
	assert listed == ['credentials.txt', 'escaped.json']
	assert p.sends == 0
}

fn test_workspace_budgets_and_signature_bounds() ! {
	root := new_root()!
	defer { os.rmdir_all(root) or {} }
	s := scope(root)
	file := os.join_path(s.mounts['build']!, 'shot.txt')
	os.write_file(file, 'GIF89a\x00test')!
	mut p := &Probe{ use_machine: true }
	w := host(s, mut p)!
	refs := [reference('build', '/shot.txt')]
	text := host(Scope{ ...s, vision: false, model_id: 'text' }, mut p)!
	text.send('Inspect', refs)!
	assert p.packet.contains('a binary file of 11 bytes; not shown') && !p.packet.contains('mimeType')
	w.send('Inspect', refs, images: 0)!
	assert p.packet.contains('images past this message') && !p.packet.contains('mimeType')
	for limits in [Budget{ images: 5 }, Budget{ images: -1 }, Budget{ lines: 0 },
		Budget{ lines: 2001 }, Budget{ bytes: 0 }, Budget{ bytes: 51201 }] {
		if _ := w.send('Inspect', refs, limits) {
			assert false
		}
	}
	blocked(w, []json2.Any{})
	blocked(w, []json2.Any{len: 21, init: refs[0]})
	assert p.sends == 2
	os.write_file(file, 'RIFF0000WEBP' + 'x'.repeat(20971520 - 11))!
	assert encode(w.preview(refs)!).contains('a binary file of 20971521 bytes; not shown')
	os.write_file(file, 'π'.repeat(32000))!
	packet := w.preview([]json2.Any{len: 20, init: refs[0]})!.as_map()
	blocks := packet['content']!.as_array()
	assert blocks.len == 60
	mut used := 0
	for item in blocks { used += str_field(item.as_map(), 'text').len }
	assert used <= 204800 && used >= 204600
	assert encode(blocks[58]).contains('π')
	// A multi-byte character must never be split on the shared boundary.
	assert encode(blocks[57]).contains(text_cut)
}

fn test_workspace_utf16_sort_and_exact_scope_boundaries() ! {
	assert inside(['/review'], '/review') && inside(['/review'], '/review/sub')
	assert !inside(['/review'], '/reviewer') && !inside([''], '/review')
	assert !inside(['/./'], '/review')
	mut ordered := [Ordered{Entry{ name: '\ue000' }, [u16(0xe000)]},
		Ordered{Entry{ name: '😀' }, [u16(0xd83d), 0xde00]}]
	ordered.sort_with_compare(before)
	assert ordered[0].entry.name == '😀'
}

fn latency(ns []i64) json2.Any {
	mut ordered := ns.clone()
	ordered.sort()
	return {
		'warmup':  json2.Any(10)
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   ordered[49]
		'p95Ns':   ordered[94]
		'p99Ns':   ordered[98]
	}
}

fn test_workspace_benchmark() ! {
	if os.getenv('HASHISH_WORKSPACE_FILES_BENCH') != '1' { return }
	root := new_root()!
	defer { os.rmdir_all(root) or {} }
	s := scope(root)
	f := fixture()!
	populate(s, f)!
	put(s, 0, '')!
	put(s, 1, str_field(f, 'markdown'))!
	mut p := &Probe{ use_machine: true }
	w := host(s, mut p)!
	refs := [reference('build', '/review/picture.txt'), reference('docs', '/review/check.md'),
		json2.Any({
			'path':  json2.Any('plan/outcome.md')
			'label': 'Forecast'
		})]
	mut listings := []i64{}
	mut reads := []i64{}
	mut packets := []i64{}
	for i in 0 .. 110 {
		mut timer := time.new_stopwatch()
		folder := w.list('build', '/many', false, false)!
		a := timer.elapsed().nanoseconds()
		assert folder.len == 205 && folder[0].name == 'a' && folder.last().name == 'f202'
		timer.restart()
		text := w.read('docs', '/review/check.md')!
		b := timer.elapsed().nanoseconds()
		assert text.text == 'From the other machine'
		timer.restart()
		w.send('Check release', refs)!
		c := timer.elapsed().nanoseconds()
		assert p.packet.contains('image/png') && p.packet.contains('From the other machine')
			&& p.packet.contains('Numbers are up.') && p.sends == i + 1
		if i >= 10 {
			listings << a
			reads << b
			packets << c
		}
	}
	println(encode(json2.Any({
		'entries':  json2.Any(205)
		'mentions': refs.len
		'list':     latency(listings)
		'read':     latency(reads)
		'send':     latency(packets)
	})))
}
