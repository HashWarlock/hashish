module durable

import hashish.internal.chord
import hashish.internal.model { digest, field, parse_json, sha, str_field }
import hashish.internal.storage { private_sqlite_writer }
import json2
import os
import rand

const graph_actor = 'mapper@sha256:' + 'a'.repeat(64)
const graph_job = 'ffffffff-a111-4111-8111-ffffffffffff'
const graph_check = '00000000-b222-4222-8222-000000000000'

fn graph_edit(room string, revision int, action string) map[string]json2.Any {
	return {
		'id':        json2.Any(room)
		'requestId': rand.uuid_v4()
		'action':    action
		'revision':  revision
	}
}

fn graph_room(root string) !string {
	room := rand.uuid_v4()
	mut create := graph_edit(room, 0, 'create')
	create['title'] = 'Internal details'
	apply(root, 'shop', graph_actor, create)!
	return room
}

fn graph_generate(root string, room string) ! {
	mut gen := graph_edit(room, 1, 'generate')
	gen['requestId'] = graph_job
	gen['prompt'] = 'Private delivery question'
	gen['provider'] = 'private.model'
	gen['contextDigest'] = sha('private context')
	gen['policyDigest'] = sha('private policy')
	gen['retryPolicy'] = parse_json('{"enabled":true,"maxRetries":3,"baseDelayMs":2000,"maxAgentDelayMs":60000}')!
	generate(root, 'shop', graph_actor, gen)!
}

fn graph_submit(root string, room string, revision int, id string) ! {
	mut check := graph_edit(room, revision, 'submit')
	check['requestId'] = id
	check['target'] = 'component:Queue'
	check['hash'] = sha('target')
	check['skill'] = 'brief'
	submit(root, 'shop', graph_actor, check)!
}

// Compare the complete projection, including exact key sets. Nothing from
// the lease, provider, actor, prompt, preview, hashes or policy may escape.
fn graph_expect(root string, room string, revision int, nodes string) ! {
	result := room_task_graph(root, 'shop', room)!
	expected := parse_json('{"product":"shop","id":"${room}","revision":${revision},"nodes":[${nodes}],"edges":[]}')!
	assert digest(result) == digest(expected)
}

fn test_room_task_graph_live_queue_and_retry_projection() ! {
	root := os.join_path(os.temp_dir(), 'room-graph-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := graph_room(root)!
	graph_expect(root, room, 1, '')!
	graph_generate(root, room)!
	gen := '{"id":"${graph_job}","kind":"generation","status":"pending","attempt":0}'
	graph_expect(root, room, 2, gen)!
	graph_submit(root, room, 2, graph_check)!
	check := '{"id":"${graph_check}","kind":"check","status":"pending","attempt":0}'
	graph_expect(root, room, 3, check + ',' + gen)!
	start := i64(1800000000000)
	job := checkpoint(root, 'shop', graph_actor, room, graph_job, .claim, '', {}, false, start)!.as_map()
	lease := str_field(job, 'lease')
	running := '{"id":"${graph_job}","kind":"generation","status":"running","attempt":1}'
	graph_expect(root, room, 4, check + ',' + running)!
	checkpoint(root, 'shop', graph_actor, room, graph_job, .preview, lease, {
		'model': json2.Any('private.model')
		'text':  'confidential preview'
	}, false, start + 1)!
	graph_expect(root, room, 5, check + ',' + running)!
	checkpoint(root, 'shop', graph_actor, room, graph_job, .interrupt, lease, {}, true, start + 2)!
	sleep := '{"id":"${graph_job}","kind":"generation","status":"sleeping","attempt":1,"retryAt":1800000002002}'
	graph_expect(root, room, 6, check + ',' + sleep)!
	if _ := checkpoint(root, 'shop', graph_actor, room, graph_job, .claim, '', {}, false, start + 2001) {
		assert false
	}
	graph_expect(root, room, 6, check + ',' + sleep)!
	checkpoint(root, 'shop', graph_actor, room, graph_job, .claim, '', {}, false, start + 2002)!
	graph_expect(root, room, 7, check + ',' + running.replace('"attempt":1', '"attempt":2'))!
	mut cancel := graph_edit(room, 7, 'abort')
	cancel['taskId'] = graph_job
	abort(root, 'shop', graph_actor, cancel)!
	graph_expect(root, room, 8, check)!
	work := claim(root, 'shop', graph_actor, room, graph_check)!.as_map()
	fail(root, 'shop', graph_actor, room, graph_check, str_field(work, 'lease'), true)!
	graph_expect(root, room, 10, check.replace('"attempt":0', '"attempt":1'))!
	retry := claim(root, 'shop', graph_actor, room, graph_check)!.as_map()
	fail(root, 'shop', graph_actor, room, graph_check, str_field(retry, 'lease'), false)!
	graph_expect(root, room, 12, '')!
	if _ := room_task_graph(root, 'other', room) {
		assert false
	}
	if _ := room_task_graph(root, 'shop', rand.uuid_v4()) {
		assert false
	}
	if _ := room_task_graph(root, 'shop', 'invalid') {
		assert false
	}
}

fn test_room_task_graph_recovers_pre_index_room_without_mutation() ! {
	root := os.join_path(os.temp_dir(), 'room-legacy-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := graph_room(root)!
	graph_submit(root, room, 1, graph_check)!
	mut legacy := list(root, 'shop')![0].as_map().clone()
	assert 'activeTaskIds' !in legacy
	mut rename := graph_edit(room, 2, 'rename')
	rename['at'] = timestamp()
	rename['actor'] = graph_actor
	rename['title'] = 'Legacy queue'
	legacy['title'] = field(rename, 'title')
	mut put := map[string]json2.Any{}
	commit_entry(root, 'shop', sha('legacy'), 2, mut legacy, mut rename, mut put)!
	before := chord.metrics(root, 'shop')!
	graph_expect(root, room, 3, '{"id":"${graph_check}","kind":"check","status":"pending","attempt":0}')!
	assert chord.metrics(root, 'shop')! == before
}

fn test_room_task_graph_refuses_inconsistent_queue_and_checkpoint_fields() ! {
	root := os.join_path(os.temp_dir(), 'room-broken-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := graph_room(root)!
	graph_generate(root, room)!
	snapshot := chord.read(root, 'shop', room)!
	key := 'task-' + graph_job
	task := stored_task(snapshot, graph_job)!
	mut at := snapshot.revision
	for change in ['{"kind":"unknown"}', '{"kind":null}', '{"status":"completed"}',
		'{"status":"paused"}', '{"attempt":-1}', '{"attempt":0.5}', '{"attempt":1}',
		'{"lease":"exposed"}', '{"status":"running","attempt":1,"leaseUntil":123}', '{"id":"unrelated"}',
		'{"attempt":1,"retry":{"at":8000,"from":2,"reason":"transient"}}'] {
		mut damaged := task.clone()
		for k, v in parse_json(change)!.as_map() { damaged[k] = v }
		mut summary := checked_summary(snapshot, 'shop')!
		summary['revision'] = at + 1
		chord.commit(root, 'shop', room, at, rand.uuid_v4(), sha(change), {
			'summary': json2.Any(summary)
			key:       json2.Any(damaged)
		}, [])!
		at++
		if _ := room_task_graph(root, 'shop', room) {
			assert false, change
		}
	}
	for change in ['{"activeTasks":33}', '{"activeTaskIds":"wrong"}', '{"activeTasks":0}',
		'{"activeTasks":2,"activeTaskIds":["${graph_job}","${graph_job}"]}',
		'{"activeTaskIds":["${graph_check}"]}', '{"archived":true}'] {
		mut summary := checked_summary(snapshot, 'shop')!
		summary['revision'] = at + 1
		for k, v in parse_json(change)!.as_map() { summary[k] = v }
		chord.commit(root, 'shop', room, at, rand.uuid_v4(), sha(change), {
			'summary': json2.Any(summary)
			key:       json2.Any(task)
		}, [])!
		at++
		if _ := room_task_graph(root, 'shop', room) {
			assert false, change
		}
	}
}

fn test_room_task_graph_reads_one_revision_across_claim_and_queue_overflow() ! {
	root := os.join_path(os.temp_dir(), 'room-snapshot-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := graph_room(root)!
	mut jobs := []string{}
	for i in 0 .. 32 {
		job := rand.uuid_v4()
		graph_submit(root, room, i + 1, job)!
		jobs << job
	}
	jobs.sort()
	if _ := graph_submit(root, room, 33, rand.uuid_v4()) {
		assert false
	}
	mut db := private_sqlite_writer(root, chord.database)!
	db.exec('PRAGMA journal_mode=WAL')!
	db.close()
	mut view := chord.read_view(root)!
	defer { view.close() }
	assert view.select_docs('shop', room, ['summary'])!.revision == 33
	claim(root, 'shop', graph_actor, room, jobs[0])!
	pinned := room_graph_in(view, root, 'shop', room)!.as_map()
	assert field(pinned, 'revision').int() == 33
	old := field(pinned, 'nodes').as_array()
	assert old.map(str_field(it.as_map(), 'id')) == jobs
	assert old.all(str_field(it.as_map(), 'status') == 'pending')
	live := room_task_graph(root, 'shop', room)!.as_map()
	assert field(live, 'revision').int() == 34
	nodes := field(live, 'nodes').as_array()
	assert str_field(nodes.first().as_map(), 'status') == 'running'
	assert digest(nodes[1..]) == digest(old[1..])
}
