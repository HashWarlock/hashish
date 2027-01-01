module roomtranscript

import json2
import time

struct RevealAction {
	op      string
	key     string
	list    []TextRow
	origin  string
	id      i64
	writing bool
	any     bool
}

struct RevealTrace {
	opened []string
	events []RevealAction
}

struct OpenTrace {
	list []TextRow
	at   i64
	keys []string
}

struct BuildTrace {
	model   i64
	version RowVersion
	inputs  []RowInputs
	id      i64
	rows    []i64
}

struct ViewTrace {
	revision string
	checks   []string
	sessions []RevealTrace
	openings []OpenTrace
	views    []BuildTrace
}

fn view_trace() !ViewTrace {
	trace := json2.decode[ViewTrace]($embed_file('@VMODROOT/hashish/internal/roomtranscript/testdata/pi-views.json').to_string())!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.checks.len == 8
	return trace
}

fn test_opening_reveal_handles_streamed_identity_and_writing_notifications() ! {
	trace := view_trace()!
	for opening in trace.openings {
		streaming := if opening.at < 0 { ?i64(none) } else { ?i64(opening.at) }
		assert opened_texts(opening.list, streaming) == opening.keys
	}
	mut signals := 0
	for session in trace.sessions {
		mut view := reveals(session.opened)
		mut handles := map[i64]&TextReveal{}
		mut sub := i64(0)
		for action in session.events {
			match action.op {
				'arrived' { view.arrived(action.list) }
				'listen' { sub = view.subscribe()! }
				'stop' { view.unsubscribe(sub) }
				'writing' {
					signals += view.writing(action.key, action.writing).len
					assert view.any_writing() == action.any
				}
				'of', 'kept' {
					if action.op == 'of' { view.handle(action.key) }
					handle := view.kept(action.key) or {
						assert action.id == 0
						continue
					}
					assert action.id > 0
					assert handle.origin == action.origin
					if known := handles[action.id] {
						assert voidptr(known) == voidptr(handle)
					}
					handles[action.id] = handle
				}
				else {
					assert false, action.op
				}
			}
		}
	}
	assert signals == 4
}

fn test_shared_rows_replay_including_plugin_replacement_and_removal() ! {
	trace := view_trace()!
	mut rows := SharedRows{}
	mut model := i64(0)
	mut known := map[i64]i64{}
	mut reverse := map[i64]i64{}
	mut count := 0
	for view in trace.views {
		if model != view.model {
			rows.clear()
			model = view.model
		}
		spec := view.inputs
		result := rows.share(view.version, fn [spec] () []RowInputs {
			assert spec.len > 0, 'The reference shared this build'
			return spec
		})!
		assert result.rows.len == view.rows.len
		assert (view.id in known) == (spec.len == 0)
		for i in 0 .. view.rows.len + 1 {
			expected := if i == 0 { view.id } else { view.rows[i - 1] }
			actual := if i == 0 { result.id } else { result.rows[i - 1] }
			if expected in known {
				assert known[expected] == actual
			} else {
				assert actual !in reverse
				known[expected] = actual
				reverse[actual] = expected
			}
		}
		count++
	}
	assert count == 11
}

fn sample_rows() []RowInputs {
	return [RowInputs{'a:1', [i64(1)]}]
}

fn test_shared_rows_isolate_revealed_notes_and_session_and_discard_changed_rows() ! {
	mut rows := SharedRows{}
	base := RowVersion{'room', 1, 1, 1, 0}
	plain := rows.share(base, sample_rows)!
	focused := rows.share(RowVersion{ ...base, reveal: 1 }, sample_rows)!
	assert rows.share(base, sample_rows)!.id == plain.id
	assert focused.id != plain.id
	assert rows.share(RowVersion{ ...base, reveal: 2 }, sample_rows)!.id != focused.id
	normal := rows.share(RowVersion{ ...base, detail: 2 }, sample_rows)!
	assert rows.share(RowVersion{ ...base, detail: 2, reveal: 3 }, sample_rows)!.id == normal.id
	other := rows.share(RowVersion{ ...base, session: 'other' }, sample_rows)!
	assert other.rows != plain.rows
	assert rows.share(base, sample_rows)!.rows != plain.rows
	changed := rows.share(RowVersion{ ...base, items: 2 }, fn () []RowInputs {
		return [RowInputs{'a:1', [i64(2)]}]
	})!
	assert rows.share(base, sample_rows)!.rows != changed.rows
	for invalid in [RowVersion{ ...base, detail: 0 }, RowVersion{ ...base, cards: -1 },
		RowVersion{ ...base, reveal: -1 }] {
		if _ := rows.share(invalid, sample_rows) {
			assert false
		}
	}
	rows.clear()
	assert rows.levels.len == 0
	assert rows.session == ''
}

fn test_reader_build_hit_cost_and_bounded_variants() ! {
	mut rows := SharedRows{}
	version := RowVersion{'room', 1, 1, 1, 0}
	first := rows.share(version, sample_rows)!
	mut elapsed := []i64{}
	for _ in 0 .. 51 {
		timer := time.new_stopwatch()
		for _ in 0 .. 1000 {
			reused := rows.share(version, sample_rows)!
			assert reused.id == first.id
		}
		elapsed << timer.elapsed().nanoseconds()
	}
	assert rows.levels.len == 1
	assert rows.serial == 2
	elapsed.sort()
	println('Transcript 51 batches of 1000 hits in ns ${elapsed}')
}
