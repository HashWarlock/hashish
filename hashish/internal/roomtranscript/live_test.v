module roomtranscript

import json2
import time

struct Event {
	op     string
	key    string
	id     i64
	ticket i64
	input  LiveUpdate
	view   LiveSnapshot
	told   []i64
}

struct Session {
	events []Event
}

struct Builds {
mut:
	count int
}

struct Row {
	op     string
	key    string
	inputs []i64
	made   i64
	output i64
}

struct Visibility {
	mode string
	kind string
	show bool
}

struct Replay {
	revision string
	checks   []string
	sessions []Session
	rows     []Row
	queue    []Visibility
}

fn test_frame_by_frame_and_row_identity() ! {
	f := json2.decode[Replay]($embed_file('@VMODROOT/hashish/internal/roomtranscript/testdata/pi-live.json').to_string())!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert [f.checks.len, f.sessions.len, f.rows.len, f.queue.len] == [6, 6, 7, 15]
	mut count := 0
	for session in f.sessions {
		mut live := Frames{}
		for event in session.events {
			mut told := []i64{}
			match event.op {
				'subscribe' {
					assert live.subscribe(event.key)! == event.id
				}
				'unsubscribe' { live.unsubscribe(event.id) }
				'publish' {
					assert live.publish(event.input)! == event.ticket
				}
				'frame' { told = live.frame(event.ticket) }
				'settle' { told = live.settle() }
				else { return error('Unknown live operation') }
			}
			assert told == event.told, 'delivery ${count}'
			assert live.shown() == event.view, 'snapshot ${count}'
			count++
		}
	}
	assert count == 59
	mut cache := RowCache{}
	for event in f.rows {
		if event.op == 'sweep' {
			cache.sweep()
			continue
		}
		assert event.op == 'row'
		made := event.made
		mut builds := &Builds{}
		id := cache.row(event.key, event.inputs, fn [made, mut builds] () i64 {
			builds.count++
			return made
		})
		assert builds.count == int(made > 0)
		assert id == event.output
	}
	for item in f.queue {
		assert show_queued_input(item.mode, item.kind) == item.show
	}
	assert !show_queued_input('unknown', 'pi.user')
	println('PASS 6 pinned live and row callbacks, 59 events, 7 cache operations, 15 inbox decisions')
}

fn test_settled_tickets_never_drain_new_updates() ! {
	mut live := Frames{}
	id := live.subscribe('answer')!
	first := live.publish(LiveUpdate{ answer: 1 })!
	assert live.settle() == [id]
	second := live.publish(LiveUpdate{ answer: 2 })!
	assert live.frame(first).len == 0
	assert live.shown().answer == 1
	assert live.frame(second) == [id]
	assert live.shown().answer == 2
	assert live.frame(second).len == 0
	if _ := live.publish(LiveUpdate{ tools: [LiveSlot{'a', 1}, LiveSlot{'a', 2}] }) {
		assert false
	}
	assert live.settle().len == 0
	mut cache := RowCache{}
	mut args := [i64(1)]
	assert cache.row('x', args, fn () i64 { return 7 }) == 7
	args[0] = 2
	assert cache.row('x', args, fn () i64 { return 8 }) == 8
	assert cache.row('x', args, fn () i64 { return 9 }) == 8
	println('PASS stale frame, duplicate slots, private inputs and same-pass reuse')
}

fn test_answer_burst_only_wakes_its_own_listener() ! {
	mut live := Frames{}
	answer := live.subscribe('answer')!
	live.subscribe('slot:a')!
	slots := [LiveSlot{'a', 1}]
	ticket := live.publish(LiveUpdate{ tools: slots })!
	assert live.frame(ticket).len == 1
	watch := time.new_stopwatch()
	mut schedules := 0
	mut frame := i64(0)
	for i in 1 .. 10001 {
		next := live.publish(LiveUpdate{ answer: i, tools: slots })!
		if next > 0 {
			schedules++
			frame = next
		}
	}
	assert schedules == 1
	assert live.frame(frame) == [answer]
	elapsed := watch.elapsed().microseconds()
	assert live.shown().answer == 10000
	println('PASS 10000 answer changes to one frame and one listener in ${elapsed} us')
}
