module durable

import hashish.internal.model { encode, field, sha }
import json2
import strings
import os
import rand
import time

struct TranscriptViewExamples {
	revision string
	series   []TranscriptViewTrace
	matrix   TranscriptViewMatrix
}

struct TranscriptViewTrace {
	name  string
	size  i64
	steps []TranscriptViewStep
}

struct TranscriptViewStep {
	action  string
	before  i64
	ids     []i64
	edition int
	after   i64
	up_to   i64
	token   u64
	more    bool
	query   TranscriptViewRead
	items   string
	docs    int
	version u64
	newest  i64
	resume  i64
}

struct TranscriptViewMatrix {
	pool   []i64
	checks []string
	traces int
	reads  int
	states int
}

fn transcript_view_examples() !TranscriptViewExamples {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-transcript-view.json').to_string()
	samples := json2.decode[TranscriptViewExamples](raw, strict: true)!
	assert samples.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return samples
}

fn transcript_view_records(ids []i64) []TailEntry {
	return ids.map(TailEntry{ id: it, conversation_id: 1, kind: 'note' })
}

fn transcript_view_window(before i64, ids []i64, edition int) TranscriptViewWindow {
	return TranscriptViewWindow{
		conversation_id: 1
		before:          before
		entries:         transcript_view_records(ids)
		docs:            {
			'edition': json2.Any(edition)
		}
	}
}

fn transcript_view_shape(view TranscriptViewSnapshot) string {
	mut fields := []string{cap: view.items.len}
	for row in view.items {
		match row.kind {
			'entry' {
				assert row.entry.kind == 'note' && row.entry.conversation_id == 1
				fields << row.entry.id.str()
			}
			'gap' { fields << 'g' + row.after.str() + '-' + row.up_to.str() }
			'earlier' { fields << 'e' }
			else {
				assert false
			}
		}
	}
	return fields.join(',')
}

fn test_transcript_view_replays_pinned_windows_and_load_results() ! {
	examples := transcript_view_examples()!
	assert examples.series.len == 14
	mut actions := 0
	mut loads := 0
	mut joins := 0
	for trace in examples.series {
		mut t := transcript_view(1, page_size: trace.size)!
		assert t.newest() == none && t.resume() == none
		for i, step in trace.steps {
			label := trace.name + ' step ' + i.str()
			mut query := TranscriptViewRead{}
			match step.action {
				'merge' { t.merge(transcript_view_window(step.before, step.ids, step.edition))! }
				'earlier' { query = t.load_earlier()! }
				'fill' { query = t.fill_gap(step.after, step.up_to)! }
				'page' {
					t.accept_page(t.pending[step.token], transcript_view_records(step.ids), step.more)!
				}
				'fail' { t.fail_page(t.pending[step.token])! }
				else {
					assert false
				}
			}
			assert TranscriptViewRead{ ...query, instance: '' } == step.query, label
			if query.start {
				loads++
			} else if query.token > 0 {
				joins++
			}
			view := t.snapshot()!
			assert transcript_view_shape(view) == step.items, label
			assert view.items_revision == step.version, label
			assert (t.item_version() or { u64(0) }) == step.version, label
			assert field(view.docs, 'edition').int() == step.docs, label
			assert view.conversation_id == 1, label
			newest := t.newest() or { i64(0) }
			assert newest == step.newest, label
			assert (t.resume() or { i64(-1) }) == step.resume, label
			actions++
		}
		assert t.pending.len == 0 && t.loading.len == 0
	}
	assert actions == 137 && loads == 36 && joins == 9
}

struct TranscriptViewRun {
mut:
	output strings.Builder
	reads  int
	states int
}

fn (mut run TranscriptViewRun) record(t &TranscriptView) !TranscriptViewSnapshot {
	view := t.snapshot()!
	run.states++
	run.output.writeln(view.items_revision.str() + ':' + (t.resume() or { i64(-1) }).str() + ':' + transcript_view_shape(view))
	return view
}

fn transcript_view_next(mut t TranscriptView, view TranscriptViewSnapshot, gap bool) !TranscriptViewRead {
	if gap {
		for row in view.items {
			if row.kind == 'gap' {
				return t.fill_gap(row.after, row.up_to)!
			}
		}
	}
	return t.load_earlier()!
}

fn (mut run TranscriptViewRun) finish(mut t TranscriptView, q TranscriptViewRead, pool []i64) !TranscriptViewSnapshot {
	assert q.start && q.limit == 1 && q.ascending == (q.min_entry_id != 0)
	run.reads++
	run.output.writeln('q' + q.min_entry_id.str() + ',' + q.max_entry_id.str())
	mut ids := pool.filter(it >= q.min_entry_id && it <= q.max_entry_id)
	if !q.ascending { ids.reverse_in_place() }
	more := ids.len > 1
	if more { ids.trim(1) }
	t.accept_page(q, transcript_view_records(ids), more)!
	return run.record(t)!
}

// Rebuild all 15 x 15 x 15 watch triples at page size one with either
// earlier or gap priority. The pinned implementation supplies a digest per
// initial window including read bounds and every intermediate item list.
fn test_transcript_view_exhaustive_sparse_watch_interleavings() ! {
	matrix := transcript_view_examples()!.matrix
	pool := matrix.pool
	mut windows := []TranscriptViewWindow{}
	for i in 0 .. pool.len + 1 {
		before := if i == 0 { i64(0) } else { pool[i - 1] }
		for j in i .. pool.len + 1 {
			windows << transcript_view_window(before, pool[i..j], 0)
		}
	}
	assert windows.len == 15 && matrix.checks.len == windows.len
	mut traces := 0
	mut reads := 0
	mut states := 0
	for i, a in windows {
		mut run := TranscriptViewRun{ output: strings.new_builder(32768) }
		for b in windows {
			for c in windows {
				for gap in [false, true] {
					traces++
					mut t := transcript_view(1, page_size: 1)!
					t.merge(a)!
					run.record(t)!
					t.merge(b)!
					current := run.record(t)!
					pending := transcript_view_next(mut t, current, gap)!
					t.merge(c)!
					mut view := run.record(t)!
					if pending.token > 0 {
						view = run.finish(mut t, pending, pool)!
					}
					for _ in 0 .. 12 {
						next := transcript_view_next(mut t, view, true)!
						if next.token == 0 { break }
						view = run.finish(mut t, next, pool)!
					}
					top := t.newest() or { i64(0) }
					assert transcript_view_shape(view) == pool.filter(it <= top).map(it.str()).join(',')
				}
			}
		}
		assert sha(run.output.str()) == matrix.checks[i], 'Initial window ' + i.str()
		reads += run.reads
		states += run.states
	}
	assert traces == 6750 && traces == matrix.traces
	assert reads == 7166 && reads == matrix.reads
	assert states == 27416 && states == matrix.states
}

fn test_transcript_view_admission_failures_preserve_data_and_allow_retry() ! {
	for size in [i64(-1), 0, compaction_safe + 1] {
		if _ := transcript_view(1, page_size: size) {
			assert false
		}
	}
	if _ := transcript_view(0) {
		assert false
	}
	mut t := transcript_view(1, page_size: 2)!
	if _ := t.load_earlier() {
		assert false
	}
	if _ := t.fill_gap(1, 5) {
		assert false
	}
	if _ := t.snapshot() {
		assert false
	}
	t.merge(transcript_view_window(8, [i64(9), 10], 1))!
	t.merge(transcript_view_window(15, [i64(17)], 1))!
	unchanged := t.snapshot()!
	for bad in [TranscriptViewWindow{ conversation_id: 2 }, transcript_view_window(-1, [], 2),
		transcript_view_window(3, [i64(3)], 2), transcript_view_window(1, [i64(2), 2], 2),
		transcript_view_window(0, [i64(2), 1], 2), transcript_view_window(0, [compaction_safe], 2),
		transcript_view_window(compaction_safe, [], 2)] {
		t.merge(bad) or {
			assert t.snapshot()! == unchanged
			continue
		}
		assert false
	}
	if _ := t.fill_gap(4, 3) {
		assert false
	}
	if _ := t.fill_gap(0, 4) {
		assert false
	}
	if _ := t.fill_gap(4, compaction_safe + 1) {
		assert false
	}
	for ids in [[i64(8), 7, 6], [i64(9)], [i64(1), 2], [i64(7), 7], [i64(0)]] {
		read := t.load_earlier()!
		assert read.start
		t.accept_page(read, transcript_view_records(ids), false) or {
			assert t.snapshot()! == unchanged
			continue
		}
		assert false
	}
	for ids in [[i64(11), 12, 13], [i64(10)], [i64(16)], [i64(13), 12], [i64(12), 12]] {
		read := t.fill_gap(10, 17)!
		assert read.start
		t.accept_page(read, transcript_view_records(ids), false) or {
			assert t.snapshot()! == unchanged
			continue
		}
		assert false
	}
	old := t.fill_gap(10, 17)!
	t.fail_page(old)!
	retry := t.fill_gap(10, 17)!
	assert retry.start && retry.token != old.token
	mut rejected := false
	t.accept_page(old, [], false) or { rejected = true }
	assert rejected && t.snapshot()! == unchanged
	assert t.fill_gap(10, 17)!.token == retry.token
	t.accept_page(retry, transcript_view_records([i64(11), 15]), false)!
	assert transcript_view_shape(t.snapshot()!) == 'e,9,10,11,15,17'
}

fn test_transcript_view_reset_drops_old_tickets_and_preserves_previous_snapshots() ! {
	mut t := transcript_view(1)!
	t.merge(transcript_view_window(2, [i64(3)], 1))!
	t.merge(transcript_view_window(7, [i64(9)], 1))!
	old := t.snapshot()!
	earlier := t.load_earlier()!
	gap := t.fill_gap(3, 9)!
	assert earlier.limit == 50 && gap.limit == 50
	t.reset()
	assert t.newest() == none && t.resume() == none && t.item_version() == none
	if _ := t.snapshot() {
		assert false
	}
	t.merge(transcript_view_window(2, [i64(5)], 2))!
	next := t.load_earlier()!
	assert next.start && next.token > gap.token
	mut failures := 0
	t.accept_page(earlier, transcript_view_records([i64(2)]), false) or { failures++ }
	t.fail_page(gap) or { failures++ }
	assert failures == 2
	assert t.load_earlier()!.token == next.token
	t.accept_page(next, transcript_view_records([i64(2), 1]), false)!
	now := t.snapshot()!
	assert now.items_revision > old.items_revision
	assert transcript_view_shape(now) == '1,2,5'
	assert transcript_view_shape(old) == 'e,3,g3-9,9'
	assert field(old.docs, 'edition').int() == 1
	assert field(now.docs, 'edition').int() == 2
}

fn test_transcript_view_fork_entries_and_summary_fields_are_detached() ! {
	mut t := transcript_view(2)!
	data := {
		'data': json2.Any([json2.Any({
			'note': json2.Any('Keep launch time')
		})])
	}
	entry := TailEntry{ id: 9, conversation_id: 1, head: 5, kind: 'summary', fields: data }
	t.merge(TranscriptViewWindow{
		conversation_id: 2
		conversation:    data
		docs:            data
		entries:         [entry, TailEntry{ id: 10, conversation_id: 2, kind: 'note' }]
	})!
	mut source := data['data']!.as_array()[0].as_map()
	source['note'] = 'source changed'
	first := t.snapshot()!
	assert first.items[0].entry.head == 5 && first.items[0].entry.conversation_id == 1
	assert first.items[1].entry.conversation_id == 2
	for value in [first.conversation, first.docs, first.items[0].entry.fields] {
		mut result := value['data']!.as_array()[0].as_map()
		assert result['note']!.str() == 'Keep launch time'
		result['note'] = 'read changed'
	}
	second := t.snapshot()!
	for value in [second.conversation, second.docs, second.items[0].entry.fields] {
		assert value['data']!.as_array()[0].as_map()['note']!.str() == 'Keep launch time'
	}
}

fn test_transcript_view_benchmark() ! {
	if os.getenv('HASHISH_TRANSCRIPT_VIEW_BENCH') != '1' { return }
	mut ids := []i64{cap: 4096}
	for i in 1 .. 4097 { ids << i64(i) * 3 }
	low := transcript_view_window(0, ids[..2000], 0)
	high := transcript_view_window(ids[2095], ids[2096..], 1)
	page := transcript_view_records(ids[2000..2096])
	mut samples := []i64{cap: 100}
	for iteration in 0 .. 110 {
		mut t := transcript_view(1, page_size: 100)!
		t.merge(low)!
		t.merge(high)!
		query := t.fill_gap(ids[1999], ids[2096])!
		assert query.start && query.min_entry_id == ids[1999] + 1 && query.max_entry_id == ids[2095]
		timer := time.new_stopwatch()
		t.accept_page(query, page, false)!
		result := t.snapshot()!
		ns := timer.elapsed().nanoseconds()
		assert result.items.len == ids.len
		for j, row in result.items {
			assert row.entry.id == ids[j]
		}
		if iteration >= 10 { samples << ns }
	}
	mut sorted := samples.clone()
	sorted.sort()
	println(encode(json2.Any({
		'entries': json2.Any(ids.len)
		'loaded':  page.len
		'warmup':  10
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	})))
}

// Exercise the adapter boundary with real SQLite reads. The fixed revision
// preserves this synthetic room's original ordinal space after a reset.
fn transcript_view_room_page(root string, room string, revision int, q TranscriptViewRead) !([]TailEntry, bool) {
	mut filter := {
		'atRevision': json2.Any(revision)
		'limit':      q.limit
		'maxEntry':   q.max_entry_id
	}
	if q.ascending {
		filter['order'] = 'ascending'
		filter['minEntry'] = q.min_entry_id
	}
	page := transcript_page(root, 'shop', room, filter)!.as_map()
	assert field(page, 'revision').int() == revision
	mut records := []TailEntry{}
	for row in field(page, 'items').as_array() {
		record := row.as_map()
		assert field(record, 'sourceId').str() == room
		records << TailEntry{
			id:              field(record, 'id').i64()
			conversation_id: 1
			kind:            'note'
			fields:          record
		}
	}
	if !q.ascending { records.reverse_in_place() }
	return records, field(page, 'more').bool()
}

fn test_transcript_view_reassembles_pinned_room_pages_after_storage_reset() ! {
	root := os.join_path(os.temp_dir(), 'transcript-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	mut t := transcript_view(1, page_size: 2)!
	for i in 0 .. 9 {
		mut args := {
			'id':        json2.Any(room)
			'requestId': rand.uuid_v4()
			'revision':  i
			'action':    'message'
		}
		if i == 0 {
			args['action'] = 'create'
			args['title'] = 'Inspection'
		} else if i == 8 {
			args['action'] = 'reset'
		} else {
			args['message'] = 'Note ' + i.str()
		}
		apply(root, 'shop', 'reader@' + sha('transcript reader'), args)!
		if i in [3, 7] {
			entries, more := transcript_view_room_page(root, room, i + 1, TranscriptViewRead{ limit: 1, max_entry_id: i })!
			assert more
			t.merge(TranscriptViewWindow{ conversation_id: 1, before: i - 1, entries: entries })!
		}
	}
	assert transcript_view_shape(t.snapshot()!) == 'e,3,g3-7,7'
	for _ in 0 .. 3 {
		issued := transcript_view_next(mut t, t.snapshot()!, true)!
		assert issued.start
		entries, more := transcript_view_room_page(root, room, 8, issued)!
		t.accept_page(issued, entries, more)!
	}
	complete := t.snapshot()!
	assert transcript_view_shape(complete) == '1,2,3,4,5,6,7'
	for i, item in complete.items {
		assert field(item.entry.fields, 'message').str() == 'Note ' + (i + 1).str()
	}
	t.reset()
	empty, more := transcript_view_room_page(root, room, 9, TranscriptViewRead{ limit: 1, max_entry_id: 7 })!
	assert empty.len == 0 && !more
	t.merge(TranscriptViewWindow{ conversation_id: 1, entries: empty })!
	assert t.snapshot()!.items.len == 0
}

fn test_transcript_view_rejects_ticket_from_another_reader_of_same_room() ! {
	mut first := transcript_view(1)!
	mut second := transcript_view(1)!
	window := transcript_view_window(2, [i64(3)], 1)
	first.merge(window)!
	second.merge(window)!
	old := first.load_earlier()!
	current := second.load_earlier()!
	assert old.token == current.token
	assert old.instance != current.instance
	before := second.snapshot()!
	mut failures := 0
	second.accept_page(old, transcript_view_records([i64(2)]), false) or { failures++ }
	second.fail_page(old) or { failures++ }
	joined := second.load_earlier()!
	assert !joined.start
	second.fail_page(joined) or { failures++ }
	assert failures == 3 && second.snapshot()! == before
	second.accept_page(current, transcript_view_records([i64(2), 1]), false)!
	assert transcript_view_shape(second.snapshot()!) == '1,2,3'
}
