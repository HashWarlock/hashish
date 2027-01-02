module testing

// Pi things/removal.ts, store.ts and tree.ts (MIT, docs/vroom/PI-LICENSE).
// The fixture keeps the cut and its work in the same Chord revision.
// No path, principal, callback, input or error text goes into the job.
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_digest, valid_uuid }
import json2

const sweep_prefix = 'sweep/'
const gone_prefix = 'gone/'
const retire_space_prefix = 'retireSpace/'

fn workspace_job(key string) bool {
	return key.starts_with(sweep_prefix) || key.starts_with(gone_prefix) || key.starts_with(retire_space_prefix)
}

struct SweepNode {
	parent   string
	kind     string
	archived bool
}

struct WorkspaceJob {
	key  string
	id   string
	kind string
mut:
	nodes    map[string]SweepNode
	archived bool
	running  string
	paused   string
	table    string
	crashes  int
	attempts int
}

fn (mut v PeopleView) queue_sweep(root string, cut map[string]bool) ! {
	mut job := WorkspaceJob{ key: sweep_prefix + root, id: root }
	for id, _ in cut {
		if sweep_prefix + id in v.docs || gone_prefix + id in v.docs || retire_space_prefix + id in v.docs {
			return error(unavailable)
		}
		parent := if id == root { '' } else { v.parent_of(id) }
		job.nodes[id] = SweepNode{parent, str_field(v.workspace_row(id), 'kind'), v.stamp(id)! > 0}
	}
	v.put_workspace_job(job)
}

fn (mut v PeopleView) put_workspace_job(job WorkspaceJob) {
	mut nodes := map[string]json2.Any{}
	for id, node in job.nodes {
		nodes[id] = json2.Any({
			'parent':   json2.Any(node.parent)
			'kind':     node.kind
			'archived': node.archived
		})
	}
	v.docs[job.key] = json2.Any({
		'nodes':    json2.Any(nodes)
		'kind':     job.kind
		'archived': job.archived
		'running':  job.running
		'paused':   job.paused
		'table':    job.table
		'crashes':  job.crashes
		'attempts': job.attempts
	})
}

fn (v &PeopleView) vacant_workspace(id string) bool {
	return id != v.config.pi && !v.known(id) && (directory_id(id) || id in v.config.workspaces)
		&& 'thing/' + id !in v.docs && 'person/' + id !in v.docs && 'group/' + id !in v.docs && 'invite/' + id !in v.docs
}

// A malformed job cannot acquire a live workspace or invent a path out
// of its cut. The retained dynamic line must agree with its parent edge.
fn (v &PeopleView) workspace_job_row(key string) !WorkspaceJob {
	row := v.row(key)!
	id := key.all_after('/')
	raw := field(row, 'nodes')
	kind := str_field(row, 'kind')
	paused := str_field(row, 'paused')
	running := str_field(row, 'running')
	table := str_field(row, 'table')
	crashes := people_time(field(row, 'crashes'))!
	attempts := people_time(field(row, 'attempts'))!
	if !workspace_job(key) || !v.vacant_workspace(id) || 'workspace/' + id in v.docs
		|| row.len != 8 || raw !is map[string]json2.Any || field(row, 'archived') !is bool
		|| field(row, 'kind') !is string || field(row, 'running') !is string || field(row, 'paused') !is string
		|| field(row, 'table') !is string || attempts > max_int || crashes > 4 || (running == '' && crashes != 0)
		|| (running != '' && !valid_uuid(running)) || (paused == '' && table != '')
		|| (paused != '' && (!valid_uuid(paused) || running != '' || attempts != 0 || !valid_digest(table))) {
		return error(unavailable)
	}
	mut job := WorkspaceJob{
		key:      key
		id:       id
		kind:     kind
		archived: field(row, 'archived').bool()
		paused:   paused
		running:  running
		table:    table
		crashes:  int(crashes)
		attempts: int(attempts)
	}
	nodes := raw.as_map()
	if !key.starts_with(sweep_prefix) {
		if nodes.len != 0 || job.archived || (key.starts_with(gone_prefix) && kind != '')
			|| (key.starts_with(retire_space_prefix) && !make_kind_name(kind)) {
			return error(unavailable)
		}
		return job
	}
	if nodes.len !in 1 .. 129 || id !in nodes || kind != '' { return error(unavailable) }
	for child, value in nodes {
		if value !is map[string]json2.Any || !v.vacant_workspace(child)
			|| gone_prefix + child in v.docs || retire_space_prefix + child in v.docs {
			return error(unavailable)
		}
		item := value.as_map()
		parent := str_field(item, 'parent')
		name := str_field(item, 'kind')
		if item.len != 3 || field(item, 'parent') !is string || field(item, 'archived') !is bool
			|| !make_kind_name(name) || (child == id && parent != '')
			|| (child != id && (parent !in nodes || 'removed/' + child !in v.docs)) {
			return error(unavailable)
		}
		if child != id && child !in v.config.workspaces {
			line := v.row('workspace/' + child)!
			if parent != str_field(line, 'parent') || name != str_field(line, 'kind') {
				return error(unavailable)
			}
		}
		job.nodes[child] = SweepNode{parent, name, field(item, 'archived').bool()}
	}
	mut linked := {
		id: true
	}
	for child, _ in job.nodes {
		mut path := []string{}
		mut at := child
		for at !in linked {
			if path.len >= nodes.len { return error(unavailable) }
			path << at
			at = job.nodes[at].parent
		}
		for member in path { linked[member] = true }
	}
	return job
}

// Like workspaces.children.page(parent, 1), take the first child at each
// level. Rebuild the index from outstanding edges after every commit.
fn (job WorkspaceJob) leaf() !string {
	mut first := map[string]string{}
	for id, node in job.nodes {
		if node.parent != '' && (node.parent !in first || id < first[node.parent]) {
			first[node.parent] = id
		}
	}
	mut at := job.id
	for _ in 0 .. job.nodes.len {
		if at !in first { return at }
		at = first[at]
	}
	return error(unavailable)
}

// The callbacks are separate durable deliveries. A missing workspace
// maker can delay its own retirement without blocking any other kind.
fn (mut v PeopleView) consume_leaf(mut job WorkspaceJob, at string) !bool {
	mut children := 0
	for _, node in job.nodes { if node.parent == at { children++ } }
	root := at == job.id
	if !contracts.workspace_clear(at in job.nodes, v.known(at), at == v.config.pi, children, job.nodes.len, root)
		|| job.leaf()! != at {
		return error(unavailable)
	}
	node := job.nodes[at] or { return error(unavailable) }
	v.docs.delete('workspace/' + at)
	if at !in v.config.workspaces { v.docs.delete('removed/' + at) }
	for key in v.docs.keys() {
		if key.starts_with('detached/' + at + '/') { v.docs.delete(key) }
	}
	job.nodes.delete(at)
	notice := contracts.workspace_archive_notice(job.archived, node.archived, root)
	if root {
		v.docs.delete(job.key)
	} else {
		job.archived = notice == 1
		v.put_workspace_job(job)
	}
	v.put_workspace_job(WorkspaceJob{ key: gone_prefix + at, id: at })
	v.put_workspace_job(WorkspaceJob{ key: retire_space_prefix + at, id: at, kind: node.kind })
	return notice == 2
}
