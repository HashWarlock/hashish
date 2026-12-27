module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import rand
import time

const session_start = '{"op":"start","requestId":"release","policy":"any","calls":[{"key":"a","tool":"research","match":"route-a","input":{"topic":"API"}},{"key":"b","tool":"research","match":"route-b","input":{"topic":"Gateway"}}]}'
const session_step = '{"op":"step","requestId":"release"}'
const session_graph = '{"op":"graph"}'
const session_a = '{"match":"route-a","payload":{"text":"approved"}}'
const session_b = '{"match":"route-b","payload":{"text":"ready"}}'

fn session_dir() !string {
	root := os.join_path(os.temp_dir(), 'vroom-wait-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

struct SessionLog {
mut:
	frames []string
	ends   []string
}

fn (mut log SessionLog) observe(s TaskSession) !(i64, json2.Any) {
	return s.watch(fn [mut log] (frame json2.Any) ! {
		log.frames << encode(frame)
	}, fn [mut log] (reason string) ! {
		log.ends << reason
	})!
}

fn test_task_session_observers_see_only_successful_visible_publications() ! {
	root := session_dir()!
	defer { os.rmdir_all(root) or {} }
	s := open_task_session(root, 'observers', 'create', 'test', review_tools())!
	mut left := &SessionLog{}
	mut right := &SessionLog{}
	one, first := left.observe(s)!
	_, second := right.observe(s)!
	assert encode(first) == encode(second)
	assert encode(first) == '{"sequence":1,"tasks":[]}'
	_, _ := s.watch(fn (_ json2.Any) ! { return error('Observer stopped') }, fn (reason string) ! {
		assert reason == 'listener_error'
	})!
	s.exchange(session_start)!
	assert s.ingest(session_b)!.str() == 'delivered'
	assert s.ingest(session_b)!.str() == 'duplicate'
	assert left.frames.len == 1 && left.frames == right.frames
	assert s.exchange(session_start)!.as_map()['id']!.i64() == 2
	first_wake := s.exchange(session_step)!
	assert encode(first_wake).contains('"ended":[4]')
	assert s.exchange(session_step)! is json2.Null
	assert left.frames.len == 2 && left.frames == right.frames
	for i, frame in left.frames {
		assert field(parse_json(frame)!.as_map(), 'sequence').i64() == [i64(2),4][i]
		for hidden in ['route-', 'Gateway', 'ready', 'report', 'results', 'memos'] {
			assert !frame.contains(hidden)
		}
	}
	assert !left.frames[1].contains('"id":4')
	s.detach(one)!
	assert s.ingest(session_a)!.str() == 'delivered'
	s.exchange(session_step)!
	assert left.frames.len == 2 && left.ends == ['stopped']
	assert right.frames.last() == '{"sequence":6,"tasks":[]}'
	s.close()
	s.close()
	assert right.ends == ['ended']
}

fn test_task_session_validates_before_install_and_rejects_stale_visibility() ! {
	root := session_dir()!
	defer { os.rmdir_all(root) or {} }
	s := open_task_session(root, 'checks', 'create', 'test', review_tools())!
	if _ := open_task_session(root, 'checks', 'write', 'test', review_tools()) { assert false }
	for bad in [session_start.replace('route-b','route-a'),session_start.replace('"b"','"a"'),
		session_start.replace('research','shell'),session_start.replace('API',''),
		session_start.replace('"any"','"all"'),session_start.replace('API','x'.repeat(769))] {
		if _ := s.exchange(bad) { assert false }
	}
	assert encode(s.exchange(session_graph)!) == '{"sequence":1,"tasks":[]}'
	s.exchange(session_start)!
	for bad in [session_a.replace('"match"', '"match":"b","match"'),
		session_a.replace('{"match"','{"op":"step","match"'), '{"match":"route-a"}'] {
		if _ := s.ingest(bad) { assert false }
	}
	assert s.ingest(session_b.replace('ready',''))!.str() == 'invalid'
	assert s.ingest(session_a)!.str() == 'delivered'
	s.close()
	if _ := open_task_session(root, 'checks', 'write', 'test', [review_tools()[1]]) { assert false }
	first := review_tools()[0]
	if _ := open_task_session(root, 'checks', 'write', 'test', [TaskTool{...first, version: 2}]) { assert false }
	resumed := open_task_session(root, 'checks', 'write', 'test', review_tools())!
	defer { resumed.close() }
	mut log := &SessionLog{}
	_, view := log.observe(resumed)!
	assert field(view.as_map(),'sequence').i64() == 3
	// A competing raw store commit must fence out the stale proposal.
	other := open_chord_store(root,'checks','write','test')!
	defer { other.close() }
	other.exchange('{"op":"commit","expectedSequence":3,"batches":[[{"type":"conversation","value":{"id":99}}]]}')!
	if _ := resumed.exchange(session_step) { assert false }
	assert resumed.is_closed()
	assert log.frames.len == 0 && log.ends == ['failed']
	if _ := open_task_session(root, 'checks','read','test', review_tools()) { assert false }
}

// The first callback can run again after the second one fails. Only
// successful commits advance a task. Keep both callbacks replay-safe.
fn test_task_session_continuation_failure_leaves_the_pair_pending() ! {
	root := session_dir()!
	defer { os.rmdir_all(root) or {} }
	tool := review_tools()[0]
	failing := TaskTool{
		...tool
		finish: fn [tool] (input json2.Any, payload json2.Any) !json2.Any {
			if str_field(input.as_map(), 'topic') == 'Gateway' { return error('Private detail') }
			return tool.finish(input, payload)!
		}
	}
	s := open_task_session(root, 'retry', 'create', 'test', [failing])!
	defer { s.close() }
	s.exchange(session_start)!
	s.ingest(session_b)!
	s.ingest(session_a)!
	before := encode(s.exchange(session_graph)!)
	if _ := s.exchange(session_step) { assert false } else { assert !err.msg().contains('Private detail') }
	assert before == encode(s.exchange(session_graph)!)
	s.close()
	resumed := open_task_session(root, 'retry', 'write', 'test', [tool])!
	defer { resumed.close() }
	assert before == encode(resumed.exchange(session_graph)!)
	assert resumed.ingest(session_a)!.str() == 'duplicate'
	assert resumed.ingest(session_b)!.str() == 'duplicate'
	result := encode(resumed.exchange(session_step)!)
	assert result.contains('"ended":[3,4]')
	assert result.contains('"results":{"a":"API: approved","b":"Gateway: ready"}')
	assert encode(resumed.exchange(session_step)!) == 'null'
}

fn test_task_session_matches_pi_at_each_command() ! {
	root := session_dir()!
	defer { os.rmdir_all(root) or {} }
	suite := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-task-session.json').to_string())!.as_map()
	assert str_field(suite, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut frames := 0
	for item in field(suite, 'cases').as_array() {
		name := str_field(item.as_map(), 'name')
		s := open_task_session(root, name, 'create', 'test', review_tools())!
		defer { s.close() }
		for pair in field(item.as_map(),'requests').as_array() {
			row := pair.as_map()
			reply := s.exchange(encode(field(row,'request')))!
			assert render(reply,.canonical) == render(field(row,'result'),.canonical)
			assert field(s.exchange(session_graph)!.as_map(),'sequence').i64() == field(row,'sequence').i64()
			frames++
		}
	}
	assert frames == 72
}

fn test_resume_two_keyed_children_after_restart() ! {
	root := session_dir()!
	defer { os.rmdir_all(root) or {} }
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{}
	for i in 0 .. (if measuring { 110 } else { 1 }) {
		name := 'pair-' + i.str()
		timer := time.new_stopwatch()
		s := open_task_session(root,name,'create','test',review_tools())!
		s.exchange(session_start)!
		s.ingest(session_b)!
		s.close()
		w := open_task_session(root,name,'write','test',review_tools())!
		one := w.exchange(session_step)!
		w.ingest(session_a)!
		w.close()
		last := open_task_session(root,name,'write','test',review_tools())!
		two := last.exchange(session_step)!
		last.close()
		elapsed := timer.elapsed().nanoseconds()
		assert encode(one).contains('"ended":[4]')
		assert encode(two).contains('"done":[4,3]')
		assert encode(two).contains('"results":{"a":"API: approved","b":"Gateway: ready"}')
		if i >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(encode({
		'children': json2.Any(2)
		'commits': 6
		'reopens': 2
		'warmup': 10
		'samples': samples.len
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
		'ns': json2.Any(samples.map(json2.Any(it)))
	}))
}
