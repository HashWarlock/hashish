module roomplugins

import hashish.internal.model { digest, encode, parse_json }
import json2
import os

fn test_replay_pi_collector_events_and_virtual_clock() ! {
	path := os.join_path(os.dir(@FILE), '..', '..', 'testing', 'testdata', 'pi-page-error-collector.json')
	fixture := parse_json(os.read_file(path)!)!
	assert source_text(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	traces := source_list(fixture, 'traces')
	assert traces.len == 7
	mut total := 0
	for trace in traces {
		mut pages := map[string]PageCollector{}
		mut sent := []json2.Any{}
		for event in source_list(trace, 'events') {
			op := source_text(event, 'op')
			at := source_value(event, 'at').i64()
			if op == 'tick' {
				for _, mut page in pages {
					due := page.deadline()
					if batch := page.flush(at) {
						read_incidents(batch)!
						sent << json2.Any({
							'at':     json2.Any(due)
							'report': batch
						})
						total++
					}
				}
				continue
			}
			id := source_text(event, 'page')
			if id !in pages { pages[id] = new_collector(id)! }
			match op {
				'connect' { pages[id].connect(at) }
				'changed' { pages[id].scripts_changed() }
				'error' {
					pages[id].capture(PageFault{
						kind:       source_kind(event)
						message:    source_text(event, 'message')
						what:       source_text(event, 'what')
						stack:      source_text(event, 'stack')
						components: source_text(event, 'components')
						object_id:  source_value(event, 'id').i64()
						filename:   source_text(event, 'filename')
						line:       source_value(event, 'line').i64()
						column:     source_value(event, 'column').i64()
					}, at)!
				}
				else {
					assert false
				}
			}
		}
		assert digest(json2.Any(sent)) == digest(source_value(trace, 'transmissions')), source_text(trace, 'name') + encode(json2.Any(sent))
	}
	assert total == 10
}

fn test_v8_and_webkit_frames_dedup_and_count_timer_preemption() ! {
	mut page := new_collector('p')!
	page.connect(1000000)
	page.capture(PageFault{ kind: 'uncaught', message: 'forwarded', forwarded: true }, 1000000)!
	if _ := page.flush(1000000) {
		assert false
	}
	one := PageFault{ kind: 'rejection', message: '😺'.repeat(1001), stack: 'Error\n at https://x:8888/a:1:22\n Widget@http://x:8080/b:2:3\n@file:///c:3:0\n at open (vroom:/page:1:4)\n at f (unused:4:-3)' }
	page.capture(one, 1000010)!
	assert page.deadline() == 1001010
	first := page.flush(1001010) or { return error('new entry missing') }
	item := source_list(first, 'errors')[0]
	assert source_text(item, 'message') == '😺'.repeat(1000)
	frames := source_list(item, 'frames')
	assert frames.len == 4
	assert source_text(frames[0], 'fn') == '' && source_text(frames[0], 'url') == 'https://x:8888/a'
	assert source_text(frames[1], 'fn') == 'Widget' && source_text(frames[1], 'url') == 'http://x:8080/b'
	assert source_text(frames[2], 'fn') == '' && source_text(frames[2], 'url') == 'file:///c'
	assert source_text(frames[3], 'fn') == 'open'
	page.capture(one, 1001011)!
	assert page.deadline() == 1011010
	page.capture(PageFault{ kind: 'reported', message: 'new', what: 'file' }, 1001012)!
	assert page.deadline() == 1002012
	second := page.flush(1002012) or { return error('counts did not join the new batch') }
	assert source_list(second, 'counts').len == 1 && source_list(second, 'errors').len == 1
	page.capture(one, 1002013)!
	page.scripts_changed()
	if _ := page.flush(1012012) {
		assert false
	}
}

fn test_unconnected_bounds_and_forgetting_oldest_known_key() ! {
	mut page := new_collector('p')!
	for i in 0 .. 22 {
		page.capture(PageFault{ kind: 'render', message: i.str() }, 1000000 + i64(i) * 60000)!
	}
	assert page.deadline() == 0
	assert page.lost == 2 && page.pending.len == 20
	page.connect(3000000)
	first := page.flush(3001000) or { return error('missing offline batch') }
	read_incidents(first)!
	assert source_value(first, 'dropped').int() == 2
	for batch in 1 .. 6 {
		now := 3001000 + i64(batch) * 60000
		for i in 0 .. 20 {
			page.capture(PageFault{ kind: 'render', message: (batch * 20 + i).str() }, now)!
		}
		page.flush(now + 1000) or { return error('missing batch') }
	}
	assert page.known.len == 100
	page.capture(PageFault{ kind: 'render', message: '0' }, 4000000)!
	assert page.pending.len == 1
}
