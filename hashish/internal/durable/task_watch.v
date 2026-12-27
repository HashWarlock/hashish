module durable

import json2

fn (r &TaskRunner) registry() TaskGraphRegistry {
	mut definitions := {task_parent_kind: TaskGraphDefinition{version: 1}}
	for name, binding in r.tools {
		definitions[name] = TaskGraphDefinition{version: binding.tool.version}
	}
	return TaskGraphRegistry{definitions: definitions}
}

fn (r &TaskRunner) seed() TaskGraphCommit {
	mut tasks := []TaskGraphRecord{}
	for _, group in r.groups { tasks << group.graph() }
	return TaskGraphCommit{tasks: tasks}
}

fn task_snapshot(graph TaskGraph, seq i64) json2.Any {
	mut tasks := []json2.Any{}
	for id in graph.tasks.keys().sorted() {
		node := graph.tasks[id]
		mut item := {'id': json2.Any(id), 'kind': node.kind, 'status': node.state.status}
		if node.owner != 0 { item['owner'] = node.owner }
		if node.state.status == 'waiting' {
			item['on'] = node.state.on.map(json2.Any(it))
			item['policy'] = node.state.policy
		}
		tasks << json2.Any(item)
	}
	return {'sequence': json2.Any(seq), 'tasks': tasks}
}

fn (r &TaskRunner) snapshot() !json2.Any {
	cold := TaskGraphMount{}
	mount, _ := cold.project(r.seed(), r.registry(), true)!
	return task_snapshot(mount.value, r.seq())
}

// The caller receives an initial snapshot plus a token, then one
// detached snapshot at each visibly changed durable revision. Readers
// hold stable snapshots and cannot subscribe to another process.
pub fn (session TaskSession) watch(advance fn (json2.Any) !, end fn (string) !) !(i64, json2.Any) {
	mut r := session.owner
	r.enter()!
	defer { r.leave() }
	if !r.writable { return error(task_invalid) }
	runner := session.owner
	observer := TaskGraphObserver{
		watch: true
		advance: fn [runner, advance] (frame TaskGraphFrame) ! {
			advance(task_snapshot(frame.value, runner.seq()))!
		}
		end: end
	}
	seed := if r.view.observers() == 0 { r.seed() } else { TaskGraphCommit{} }
	attached := r.view.attach(seed, r.registry(), observer)!
	return attached.token, task_snapshot(attached.value, r.seq())
}

pub fn (session TaskSession) detach(token i64) ! {
	mut r := session.owner
	r.enter()!
	defer { r.leave() }
	r.view.detach(token)
}
