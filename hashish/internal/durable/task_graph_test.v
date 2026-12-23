module durable

import hashish.internal.model { encode }
import json2
import os
import time

struct GraphExamples {
	revision  string
	cases     []GraphCase
	walks     []GraphWalk
	lifecycle []GraphLife
	shape     GraphShape
}

struct GraphShape {
	tasks int
	owned []i64
}

struct GraphCase {
	seed     TaskGraphCommit
	registry TaskGraphRegistry
	initial  []TaskGraphNode
	updates  []GraphUpdate
}

struct GraphUpdate {
	commit   TaskGraphCommit
	registry ?TaskGraphRegistry
	frames   []GraphExpected
}

struct GraphExpected {
	nodes []TaskGraphNode
	ops   []TaskGraphOp
}

struct GraphWalk {
	id       i64
	all      bool
	on       []i64
	expected []i64
}

struct GraphLife {
	failed  bool
	bad     []string
	good    []string
	aborted string
	stopped string
	watch   string
	calls   int
	reports int
}

struct GraphJournal {
mut:
	frames []TaskGraphFrame
	ends   []string
}

fn (mut log GraphJournal) listen(watch bool) TaskGraphObserver {
	return TaskGraphObserver{
		watch:   watch
		advance: fn [mut log] (frame TaskGraphFrame) ! {
			log.frames << frame
		}
		end:     fn [mut log] (reason string) ! {
			log.ends << reason
		}
	}
}

fn graph_samples() !GraphExamples {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-task-graph.json').to_string()
	samples := json2.decode[GraphExamples](raw, strict: true)!
	assert samples.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return samples
}

fn compare_graph(value TaskGraph, nodes []TaskGraphNode, label string) {
	assert value.tasks.len == nodes.len, label
	for expected in nodes {
		assert value.tasks[expected.id] == expected, label
	}
}

fn test_task_graph_replays_every_observable_revision_and_ordered_op() ! {
	samples := graph_samples()!
	assert samples.cases.len == 4 && samples.walks.len == 96
	mut events := 0
	mut frames := 0
	mut operations := 0
	for index, item in samples.cases {
		mut view := TaskGraphView{}
		mut log := &GraphJournal{}
		mut registry := item.registry
		first := view.attach(item.seed, registry, log.listen(false))!
		compare_graph(first.value, item.initial, 'initial')
		if index == 0 {
			for sample in samples.walks {
				if sample.on.len == 0 {
					actual := first.value.descendants(sample.id, sample.all)!
					assert actual == sample.expected
				} else {
					actual := first.value.wait_cycle(sample.id, sample.on)!
					assert actual == sample.expected
				}
			}
		}
		mut expected_frames := []GraphExpected{}
		for step in item.updates {
			events++
			if replacement := step.registry {
				registry = replacement
				view.refresh_blocked(registry)!
			} else {
				view.commit(step.commit, registry)!
			}
			expected_frames << step.frames
			assert log.frames.len == expected_frames.len, 'event ' + events.str()
		}
		// Compare after the final update to catch accidental mutations.
		compare_graph(first.value, item.initial, 'retained initial')
		for i, frame in log.frames {
			frames++
			expected := expected_frames[i]
			compare_graph(frame.value, expected.nodes, 'frame ' + frames.str())
			assert frame.ops == expected.ops, 'frame ops ' + frames.str()
			operations += frame.ops.len
		}
		view.detach(first.token)
		assert view.observers() == 0 && view.mount.value.tasks.len == 0
	}
	assert events == 35 && frames == 29 && operations == 40
}

fn graph_sample_record(id i64, owner i64) TaskGraphRecord {
	return TaskGraphRecord{
		id:              id
		kind:            'work'
		version:         1
		conversation_id: 1
		owner:           owner
		state:           TaskGraphState{ status: 'pending', phase: 'run' }
	}
}

fn test_task_graph_contains_faults_and_releases_last_mount() ! {
	samples := graph_samples()!
	assert samples.lifecycle.len == 2
	for row in samples.lifecycle {
		mut view := TaskGraphView{}
		mut bad := &GraphJournal{}
		mut good := &GraphJournal{}
		mut stopped := &GraphJournal{}
		mut aborted := &GraphJournal{}
		mut watch := &GraphJournal{}
		first := view.attach(TaskGraphCommit{}, TaskGraphRegistry{}, TaskGraphObserver{
			advance: fn (_ TaskGraphFrame) ! { return error('listener') }
			end:     fn [mut bad] (reason string) ! {
				bad.ends << reason
				return error('end')
			}
		})!
		seed := TaskGraphCommit{ tasks: [graph_sample_record(2, 0)] }
		second := view.attach(seed, TaskGraphRegistry{}, good.listen(false))!
		assert second.value.tasks.len == 0
		view.attach(seed, TaskGraphRegistry{}, watch.listen(true))!
		a := view.attach(seed, TaskGraphRegistry{}, aborted.listen(true))!
		b := view.attach(seed, TaskGraphRegistry{}, stopped.listen(true))!
		view.abort_watch(second.token)
		view.abort_watch(a.token)
		view.detach(b.token)
		view.detach(b.token)
		view.commit(seed, TaskGraphRegistry{})!
		view.commit(TaskGraphCommit{ tasks: [TaskGraphRecord{ id: 2, state: TaskGraphState{ status: 'terminal' } }] }, TaskGraphRegistry{})!
		view.close(row.failed)
		view.close(false)
		view.detach(first.token)
		assert bad.ends == row.bad && good.ends == row.good
		assert aborted.ends == [row.aborted] && stopped.ends == [row.stopped] && watch.ends == [row.watch]
		assert good.frames.len == row.calls && watch.frames.len == row.calls
		assert view.errors() == row.reports && view.observers() == 0
		if _ := view.attach(seed, TaskGraphRegistry{}, good.listen(false)) {
			assert false
		}
	}
}

fn test_task_graph_snapshot_rebuild_and_cancellation() ! {
	samples := graph_samples()!
	mut view := TaskGraphView{}
	mut log := &GraphJournal{}
	mut tasks := []TaskGraphRecord{}
	mut conversations := []TaskGraphConversation{}
	for i in 0 .. 513 { tasks << graph_sample_record(514 - i, 0) }
	for i in 0 .. 257 { conversations << TaskGraphConversation{1257 - i, 2} }
	seed := TaskGraphCommit{ tasks: tasks, conversations: conversations }
	cancelled := TaskGraphObserver{ ...log.listen(false), cancelled: true }
	if _ := view.attach(seed, TaskGraphRegistry{}, cancelled) {
		assert false
	}
	assert view.observers() == 0
	first := view.attach(seed, TaskGraphRegistry{}, log.listen(false))!
	assert first.value.tasks.len == samples.shape.tasks && first.value.tasks.keys()[0] == 2
	assert first.value.tasks[2].conversations == samples.shape.owned
	view.detach(first.token)
	next := view.attach(TaskGraphCommit{}, TaskGraphRegistry{}, log.listen(false))!
	assert next.value.tasks.len == 0
	view.detach(first.token)
	assert view.observers() == 1
}

fn test_task_graph_invalid_commits_never_publish_partial_nodes_or_cycles() ! {
	mut view := TaskGraphView{}
	mut log := &GraphJournal{}
	seed := TaskGraphCommit{ tasks: [graph_sample_record(2, 0)] }
	first := view.attach(seed, TaskGraphRegistry{}, log.listen(false))!
	for batch in [
		TaskGraphCommit{ tasks: [graph_sample_record(3, 4), graph_sample_record(4, 3)] },
		TaskGraphCommit{ tasks: [graph_sample_record(3, 2)], conversations: [TaskGraphConversation{1, 3}] },
		TaskGraphCommit{ tasks: [graph_sample_record(3, 2), graph_sample_record(0, 2)] },
		TaskGraphCommit{ tasks: [graph_sample_record(2, 3)] },
		TaskGraphCommit{ conversations: [TaskGraphConversation{3, 2}, TaskGraphConversation{3, 2}] },
	] {
		if _ := view.commit(batch, TaskGraphRegistry{}) {
			assert false
		}
		assert view.mount.value == first.value && log.frames.len == 0
	}
}

fn test_task_graph_deep_chain_and_bounded_traversal() ! {
	mut tasks := []TaskGraphRecord{}
	for i in 0 .. 4096 {
		tasks << graph_sample_record(i + 1, i)
	}
	mut view := TaskGraphView{}
	mut log := &GraphJournal{}
	first := view.attach(TaskGraphCommit{ tasks: tasks }, TaskGraphRegistry{}, log.listen(false))!
	assert first.value.descendants(1, false)!.len == 4095
	assert first.value.wait_cycle(4096, [i64(1)])! == [i64(1), 4096]
	if os.getenv('HASHISH_TASK_GRAPH_BENCH') != '1' { return }
	mut ns := []i64{}
	for i in 0 .. 110 {
		timer := time.new_stopwatch()
		result := first.value.descendants(1, false)!
		elapsed := timer.elapsed().nanoseconds()
		assert result.len == 4095 && result.last() == 4096
		if i >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(encode(json2.Any({
		'tasks':   json2.Any(tasks.len)
		'samples': ns.len
		'warmup':  10
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(ns.map(json2.Any(it)))
	})))
}

fn test_task_graph_limits_and_invalid_inputs_leave_mount_available() ! {
	mut view := TaskGraphView{}
	mut log := &GraphJournal{}
	observer := log.listen(false)
	registry := TaskGraphRegistry{}
	record := graph_sample_record(1, 0)
	for seed in [
		TaskGraphCommit{ memory: true },
		TaskGraphCommit{ tasks: [record, record] },
		TaskGraphCommit{ tasks: [graph_sample_record(max_graph_id + 1, 0)] },
		TaskGraphCommit{ tasks: [TaskGraphRecord{ ...record, owner: 2, background: true }] },
		TaskGraphCommit{ tasks: [TaskGraphRecord{ ...record, state: TaskGraphState{ status: 'sleeping' } }] },
		TaskGraphCommit{ tasks: [TaskGraphRecord{ ...record, state: TaskGraphState{ status: 'waiting', policy: 'invalid' } }] },
	] {
		if _ := view.attach(seed, registry, observer) {
			assert false
		}
		assert view.observers() == 0
	}
	seed := TaskGraphCommit{ tasks: [record] }
	first := view.attach(seed, registry, observer)!
	for _ in 1 .. 256 {
		view.attach(seed, registry, observer)!
	}
	if _ := view.attach(seed, registry, observer) {
		assert false
	}
	assert view.observers() == 256
	view.detach(first.token)
	last := view.attach(seed, registry, observer)!
	assert last.token != first.token && last.value == first.value
	view.close(false)
	assert view.observers() == 0 && log.ends.len == 256
}
