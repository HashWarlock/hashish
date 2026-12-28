module roombackup

import compress.gzip
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { encode, field, sha, str_field }
import json2
import os
import rand
import time

const test_key = 'a9'.repeat(32)
const product = 'shop'

fn allow_upload() ! {}

fn approve() !Authorization {
	return Authorization{true, true, true}
}

fn revoke() !Authorization {
	return Authorization{false, true, true}
}

fn workspace(name string) Scope {
	return Scope{product:product, user:sha('author'), approval:sha('reviewed'), name:name}
}

fn event(id string, revision int, action string, value string) map[string]json2.Any {
	mut e := {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  revision
		'action':    action
	}
	match action {
		'create' { e['title'] = 'Shipment' }
		'fork' {
			e['title'] = 'Branch'
			e['sourceId'] = value
			e['sourceRevision'] = 2
		}
		'put_file' {
			e['path'] = 'plan/brief.md'
			e['content'] = value
		}
		'remove_file' { e['path'] = 'plan/brief.md' }
		'message' { e['message'] = value }
		else {}
	}
	return e
}

fn sample(root string) !(string, string, map[string]json2.Any) {
	id := rand.uuid_v4()
	branch := rand.uuid_v4()
	actor := 'mapper@' + sha('author')
	durable.apply(root, product, actor, event(id, 0, 'create', ''))!
	upload := event(id, 1, 'put_file', 'Private parcel 📦\r\n')
	durable.upload(root, product, actor, upload, allow_upload)!
	durable.apply(root, product, actor, event(id, 2, 'message', 'Please review'))!
	durable.apply(root, product, actor, event(branch, 0, 'fork', id))!
	durable.apply(root, product, actor, event(id, 3, 'remove_file', ''))!
	chord.commit(root, product, 'summary-drafts-for-another-user', 0, 'request', sha('draft'),
		{'private': json2.Any('Never copy this draft')}, [])!
	chord.commit(root, 'other', id, 0, 'request', sha('other'),
		{'private': json2.Any('Another product')}, [])!
	return id, branch, upload
}

fn test_roundtrip_upload_tombstone_fork_replay_and_isolation() ! {
	dir := os.join_path(os.temp_dir(), 'vroom-copy-' + rand.uuid_v4())
	defer { os.rmdir_all(dir) or {} }
	source := os.join_path(dir, 'source')
	target := os.join_path(dir, 'private')
	fresh := os.join_path(dir, 'fresh')
	os.mkdir_all(target, mode: 0o700)!
	id, branch, upload := sample(source)!
	scope := workspace('nightly')
	expected := durable.WorkspaceTotals{2, 5, 1}
	assert backup(source, target, scope, test_key, approve)! == expected
	raw := load(target, scope.name)!
	for secret in [id, branch, test_key, 'Private parcel', 'Please review', scope.user] {
		assert !raw.bytestr().contains(secret)
	}
	record := open_archive(scope, test_key, raw)!
	assert !json2.encode(record).contains('Never copy')
	assert !json2.encode(record).contains('Another product')
	if _ := backup(source, target, scope, test_key, approve) { assert false }
	if _ := restore(fresh, target, scope, test_key, revoke) { assert false }
	assert chord.read(fresh, product, id)!.revision == 0
	assert restore(fresh, target, scope, test_key, approve)! == expected
	assert durable.workspace_history(source, product)! == durable.workspace_history(fresh, product)!
	for point in 1 .. 5 {
		assert encode(chord.at(source, product, id, point)!.docs) == encode(chord.at(fresh, product, id, point)!.docs)
	}
	assert chord.read(fresh, product, 'summary-drafts-for-another-user')!.revision == 0
	assert chord.read(fresh, 'other', id)!.revision == 0
	file := durable.file(fresh, product, branch, 'plan/brief.md', 0)!.as_map()
	assert str_field(file, 'content') == 'Private parcel 📦\r\n'
	if _ := durable.file(fresh, product, id, 'plan/brief.md', 0) { assert false }
	actor := 'mapper@' + sha('author')
	retry := durable.upload(fresh, product, actor, upload, allow_upload)!.as_map()
	assert field(retry, 'revision').int() == 2 && chord.read(fresh, product, id)!.revision == 4
	durable.apply(fresh, product, actor, event(id, 4, 'message', 'Continue'))!
	if _ := restore(fresh, target, scope, test_key, approve) { assert false }
	assert chord.read(fresh, product, id)!.revision == 5
	assert chord.read(source, product, id)!.revision == 4
}

fn test_reject_wrong_scope_key_folder_and_incomplete_bytes() ! {
	dir := os.join_path(os.temp_dir(), 'vroom-auth-' + rand.uuid_v4())
	defer { os.rmdir_all(dir) or {} }
	source := os.join_path(dir, 'source')
	target := os.join_path(dir, 'backups')
	os.mkdir_all(target, mode: 0o700)!
	sample(source)!
	scope := workspace('private')
	if _ := backup(source, target, scope, test_key, revoke) { assert false }
	assert os.ls(target)!.len == 0
	for location in [source, os.join_path(source,'.hashstack'), './relative', os.join_path(dir,'absent')] {
		if _ := backup(source, location, scope, test_key, approve) { assert false }
	}
	for name in ['', '../escape', 'sub/name', 'other\\file', 'A', 'foo.', 'a'.repeat(65)] {
		if _ := destination(name) { assert false }
	}
	backup(source, target, scope, test_key, approve)!
	bytes := load(target, scope.name)!
	for wrong in [Scope{...scope, product:'elsewhere'}, Scope{...scope, user:sha('other')},
		Scope{...scope, approval:sha('other')}, workspace('renamed')] {
		if _ := open_archive(wrong, test_key, bytes) { assert false }
	}
	if _ := open_archive(scope, '41'.repeat(32), bytes) { assert false }
	for offset in [0, 8, 20, bytes.len / 2, bytes.len - 1] {
		mut bad := bytes.clone()
		bad[offset] ^= 1
		if _ := open_archive(scope, test_key, bad) { assert false }
		if _ := open_archive(scope, test_key, bytes[..offset]) { assert false }
	}
	assert !contracts.backup_envelope(16777253, true)
}

fn test_incomplete_history_and_authorization_decisions() ! {
	dir := os.join_path(os.temp_dir(), 'vroom-reject-' + rand.uuid_v4())
	defer { os.rmdir_all(dir) or {} }
	sample(dir)!
	items := durable.workspace_history(dir, product)!
	assert items.len == 5
	// Use a real gap regardless of UUID ordering. A shorter contiguous
	// prefix can itself be a valid older snapshot.
	missing := items.filter(it.revision != 2)
	if _ := durable.check_workspace(product, missing) { assert false }
	parent := items.filter(it.revision == 4)[0].id
	orphan := items.filter(it.id != parent)
	if _ := durable.check_workspace(product, orphan) { assert false }
	mut corrupt := items.clone()
	corrupt[0] = chord.HistoryRevision{...items[0], request_id:'other'}
	if _ := durable.check_workspace(product, corrupt) { assert false }
	mut task := event(parent, 4, 'submit', '')
	task['target'] = 'component:Queue'
	task['hash'] = sha('queue')
	task['skill'] = 'brief'
	durable.submit(dir, product, 'mapper@' + sha('author'), task)!
	busy := durable.workspace_history(dir, product)!
	if _ := durable.check_workspace(product, busy) { assert false }
	assert !contracts.backup_ready(1, false, false, 0, 0)
	assert !contracts.backup_ready(0, true, false, 0, 0)
	assert !contracts.backup_ready(0, false, true, 2, 1)
	assert !contracts.backup_access('vroom.backup', false, true, true, true, true)
	assert !contracts.backup_access('vroom.restore', true, true, true, true, false)
	assert !contracts.backup_access('vroom.restore', true, false, true, true, true)
	assert !contracts.backup_access('vroom.write', true, true, true, true, true)
	assert contracts.backup_access('vroom.backup', true, true, true, true, false)
}

fn test_folder_timing() ! {
	if os.getenv('VROOM_BACKUP_BENCH') != '1' { return }
	dir := os.join_path(os.temp_dir(), 'vroom-timer-' + rand.uuid_v4())
	defer { os.rmdir_all(dir) or {} }
	source := os.join_path(dir, 'source')
	target := os.join_path(dir, 'target')
	os.mkdir_all(target, mode: 0o700)!
	sample(source)!
	for i in 0 .. 33 {
		scope := workspace('copy-' + i.str())
		fresh := os.join_path(dir, 'fresh-' + i.str())
		timer := time.new_stopwatch()
		expected := backup(source, target, scope, test_key, approve)!
		saved := timer.elapsed().nanoseconds()
		actual := restore(fresh, target, scope, test_key, approve)!
		restored := timer.elapsed().nanoseconds() - saved
		assert actual == expected
		if i >= 3 { println('${i - 2},${saved},${restored},${load(target,scope.name)!.len}') }
	}
}

struct PiFolder {
	full      bool
	reachable bool
	present   bool
	directory bool
	outside   bool
	safe      bool
	result    int
}

struct PiRestore {
	scenario string
	complete bool
	occupied bool
	accepted bool
}

struct PiTransport {
	upload bool
	code   int
	result int
}

struct PiBackups {
	revision  string
	folders   []PiFolder
	restores  []PiRestore
	transport []PiTransport
	line      string
}

fn test_pinned_folder_restore_and_radius_decisions() ! {
	source := $embed_file('testdata/pi-backup.json').to_string()
	pi := json2.decode[PiBackups](source, strict: true)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.folders.len == 64 && pi.restores.len == 8 && pi.transport.len == 8
	for f in pi.folders {
		assert contracts.backup_folder(f.full, f.reachable, f.present, f.directory, f.outside, f.safe) == f.result
	}
	for a in pi.restores {
		assert contracts.backup_publish(a.complete, !a.occupied, true, true, true) == a.accepted
	}
	for t in pi.transport {
		assert contracts.backup_status(t.upload, t.code, true, 4) == t.result
		assert contracts.backup_status(t.upload, t.code, false, 4) == 0
	}
	data := [u8(1), 2, 3]
	batch := encode_batch(data)!
	assert gzip.decompress(batch)!.bytestr() == pi.line
	assert decode_batch(batch)! == data
	for line in [pi.line.repeat(2), pi.line.replace('AQID', 'AQI!'), pi.line.replace('vroom.backup', 'other')] {
		if _ := decode_batch(gzip.compress(line.bytes())!) { assert false }
	}
	if _ := decode_batch(batch[..batch.len/2]) { assert false }
	assert !contracts.backup_chunk(wire_limit, 1)
	assert contracts.backup_chunk(wire_limit - 1, 1)
	assert contracts.backup_status(false, 200, true, 0) == 0
	assert contracts.backup_status(false, 200, true, wire_limit + 1) == 0
	assert contracts.backup_status(false, 206, true, 4) == 0
}

fn test_radius_binds_destination_and_refuses_url_and_header_injection() ! {
	server := Radius{'https://backup.invalid:8443', 'server_1', 'synthetic'}
	scope := Scope{...workspace('copy'), radius:server}
	url := server.endpoint(scope, false)!
	assert url.starts_with('https://backup.invalid:8443/v1/servers/server_1/sync/sessions/vroom-')
	assert !url.contains(scope.user) && !url.contains(scope.product) && !url.contains(server.token)
	assert server.endpoint(scope, true)! == url + '?to=1'
	assert server.endpoint(Scope{...scope, name:'copy-2'}, false)! != url
	assert scope.associated()! != workspace('copy').associated()!
	for gateway in ['http://backup.invalid','https://user@backup.invalid','https://backup.invalid/path',
		'https://backup.invalid#x','https://backup.invalid?x','https://backup.invalid\r\nX:foo'] {
		r := Radius{...server, gateway:gateway}
		if _ := r.endpoint(scope, true) { assert false }
	}
	for r in [Radius{...server,server:'../other'},Radius{...server,token:'a\r\nb'}] {
		if _ := r.endpoint(scope, true) { assert false }
	}
}
