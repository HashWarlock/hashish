module roomgit

import json2
import time

struct PaneTest {
	file string
	name string
}

struct RouteFixture {
	segments     []string
	valid        bool
	conversation string
	inner        []string
}

struct TreeRow {
	depth int
	kind  string
	path  string
	name  string
	count int
}

struct TreeFixture {
	input    Files
	within   string
	expected []TreeRow
}

struct PairFixture {
	before  string
	after   string
	defined bool
	left    [][]int
	right   [][]int
}

struct MarkFixture {
	row   int
	spans [][]int
}

struct MarksFixture {
	text  string
	marks []MarkFixture
}

struct CommentFixture {
	root  string
	notes []SentComment
	value string
}

struct SlotFixture {
	limit    int
	starts   []int
	aborted  []int
	outcomes []string
}

struct PaneFixture {
	revision   string
	tests      []PaneTest
	routes     []RouteFixture
	trees      []TreeFixture
	pairs      []PairFixture
	patches    []MarksFixture
	deliveries []CommentFixture
	loads      []SlotFixture
}

fn pane_examples() !PaneFixture {
	return json2.decode[PaneFixture]($embed_file('@VMODROOT/hashish/internal/roomgit/testdata/pi-changes-pane.json').to_string(),
		strict: true)!
}

fn tree_rows(nodes []TreeNode, depth int) []TreeRow {
	mut rows := []TreeRow{}
	for node in nodes {
		rows << TreeRow{depth, node.kind, node.path, node.name, node.files}
		if node.kind == 'file' { assert node.file.path == node.path }
		rows << tree_rows(node.children, depth + 1)
	}
	return rows
}

fn spans(values []WordRange) [][]int {
	return values.map([it.start, it.end])
}

fn test_changes_pane_replays_pinned_routes_folded_trees_marks_and_comments() ! {
	f := pane_examples()!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.tests.len == 14
	assert f.routes.len == 14
	for sample in f.routes {
		if route := changes_route(sample.segments) {
			assert sample.valid
			assert route.conversation == sample.conversation
			assert route.inner == sample.inner
			assert route.segments()! == sample.segments
		} else {
			assert !sample.valid
		}
	}
	assert f.trees.len == 5
	for sample in f.trees {
		assert tree_rows(sample.input.tree(sample.within)!, 0) == sample.expected
	}
	assert f.pairs.len == 13
	for pair in f.pairs {
		if marked := pair_marks(pair.before, pair.after) {
			assert pair.defined
			assert spans(marked.before) == pair.left
			assert spans(marked.after) == pair.right
		} else {
			assert !pair.defined
		}
	}
	assert f.patches.len == 5
	for sample in f.patches {
		review := Patch{text: sample.text}.review()!
		actual := review.word_changes()
		assert actual.len == sample.marks.len
		for expected in sample.marks {
			assert expected.row in actual
			assert spans(actual[expected.row]) == expected.spans
		}
	}
	assert f.deliveries.len == 2
	for sample in f.deliveries {
		assert comments_text(sample.root, sample.notes)! == sample.value
	}
	println('Changes pane: ${f.routes.len} routes, ${f.trees.len} trees, ${f.pairs.len} line pairs, ${f.patches.len} patches and ${f.deliveries.len} review prompts')
}

fn test_changes_refuse_ambiguous_trees_and_malformed_prompts() ! {
	for names in [['a', 'a'], ['a', 'a/b'], ['a/../b'], ['a//b'], ['/private'], ['a/'.repeat(64) + 'x']] {
		if _ := (Files{files: names.map(Change{path: it})}).tree('') { assert false }
	}
	rows := Files{files: [Change{path: 'apps-hidden/b'}]}
	if _ := rows.tree('apps') { assert false }
	if _ := (Files{folders: [Folder{'z', 0}]}).tree('') { assert false }
	if _ := (Files{folders: [Folder{'a/x', 2147483647}, Folder{'a/y', 1}]}).tree('') { assert false }
	if _ := (ChangesRoute{'0', []}).segments() { assert false }
	note := pane_examples()!.deliveries[0].notes[0]
	for bad in [SentComment{...note, body: ''}, SentComment{...note, path: '../outside'},
		SentComment{...note, body: 'x'.repeat(8001)}, SentComment{...note, side: 'new">'},
		SentComment{...note, line: 0}, SentComment{...note, end_line: 1},
		SentComment{...note, quote: []string{len: 51}}] {
		if _ := comments_text('/repo', [bad]) { assert false }
	}
	emoji := pair_marks('🚀 a', '🚀 b') or { return error('Missing emoji pair') }
	assert emoji.before == [WordRange{3, 4}]
	assert pair_marks('!'.repeat(401), '!'.repeat(401)) == none
}

fn wait_counts(slots PatchSlots, active int, waiting int) ! {
	timer := time.new_stopwatch()
	for timer.elapsed() < 10 * time.second {
		busy, queued := slots.counts()
		if busy == active && queued == waiting { return }
		time.sleep(time.millisecond)
	}
	return error('Patch queue failed to settle')
}

struct HeldLoad {
	id      int
	request PatchRequest
	started chan int
	end     chan string = chan string{cap: 1}
	answer  chan string = chan string{cap: 1}
}

fn (job HeldLoad) execute() {
	answer := job.request.run(fn [job] () !Patch {
		job.started <- job.id
		text := <-job.end
		if text == 'gone' { return error(text) }
		return Patch{text: text}
	}) or {
		job.answer <- err.msg()
		return
	}
	job.answer <- answer.text
}

fn next_start(started chan int) !int {
	select {
		id := <-started { return id }
		10 * time.second { return error('No patch started') }
	}
	return error('Unexpected closed test channel')
}

fn (job HeldLoad) result() !string {
	select {
		value := <-job.answer { return value }
		10 * time.second { return error('No patch result') }
	}
	return error('Unexpected closed test channel')
}

fn test_slots_replay_capacity_failure_and_aborted_waiter_traces() ! {
	loads := pane_examples()!.loads
	assert loads.len == 3
	for sample in loads {
		slots := patch_slots(sample.limit)!
		started := chan int{cap: 6}
		mut jobs := []HeldLoad{}
		mut order := []int{}
		for i in 0 .. sample.outcomes.len {
			job := HeldLoad{id: i, request: slots.request(), started: started}
			jobs << job
			spawn job.execute()
			if i < sample.limit { order << next_start(started)! }
			wait_counts(slots, int_min(i + 1, sample.limit), i + 1 - order.len)!
		}
		assert started.len == 0
		for i in sample.aborted {
			jobs[i].request.cancel('left')
			assert jobs[i].result()! == sample.outcomes[i]
		}
		for i, target in sample.outcomes {
			if i in sample.aborted { continue }
			jobs[i].end <- target
			assert jobs[i].result()! == target
			if i == 0 { order << next_start(started)! }
		}
		assert order == sample.starts
		assert started.len == 0
		wait_counts(slots, 0, 0)!
	}
}

fn test_abandoned_inflight_load_keeps_permit_and_discards_its_result() ! {
	if _ := patch_slots(0) { assert false }
	if _ := patch_slots(65) { assert false }
	slots := patch_slots(1)!
	started := chan int{cap: 4}
	running := HeldLoad{id: 1, request: slots.request(), started: started}
	next := HeldLoad{id: 2, request: slots.request(), started: started}
	spawn running.execute()
	assert next_start(started)! == 1
	spawn next.execute()
	wait_counts(slots, 1, 1)!
	running.request.cancel('closed')
	running.request.cancel('ignored')
	wait_counts(slots, 1, 1)!
	assert started.len == 0
	running.end <- 'private bytes'
	assert running.result()! == 'closed'
	assert next_start(started)! == 2
	next.end <- 'other patch'
	assert next.result()! == 'other patch'
	wait_counts(slots, 0, 0)!
	before := slots.request()
	before.cancel('dismissed')
	for stopped in [before, running.request, next.request] {
		if _ := stopped.run(fn () !Patch { return Patch{text: 'unexpected'} }) { assert false }
	}
	wait_counts(slots, 0, 0)!
}

fn test_cancel_between_permit_transfer_and_wakeup() ! {
	// Stop at the exact handoff point instead of relying on a timing race.
	slots := patch_slots(1)!
	request := slots.request()
	next := slots.request()
	mut queue := slots.state
	mut first := request.ticket
	mut second := next.ticket
	first.joined = true
	second.joined = true
	queue.active = 1
	queue.waiting << first
	queue.waiting << second
	queue.pass()
	assert first.granted && !second.granted
	request.cancel('gone')
	assert !first.granted && second.granted
	assert second.ready.len == 1
	request.cancel('late')
	wait_counts(slots, 1, 0)!
	next.cancel('gone')
	wait_counts(slots, 0, 0)!
}

fn test_measure_paired_lines() ! {
	mut times := []i64{}
	for i in 0 .. 1100 {
		watch := time.new_stopwatch()
		pair := pair_marks('return total * 0.9;', 'return subtotal * 0.9;') or { return error('No pair') }
		delta := watch.elapsed().nanoseconds()
		assert pair.after == [WordRange{7, 15}]
		if i >= 100 { times << delta }
	}
	times.sort()
	println('1000 warm word comparisons in ns p50=${times[499]} p95=${times[949]} p99=${times[989]}')
}
