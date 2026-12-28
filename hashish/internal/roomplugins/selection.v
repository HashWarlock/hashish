module roomplugins

import hashish.internal.contracts

fn membership(names []string) map[string]bool {
	mut set := map[string]bool{}
	for name in names { set[name] = true }
	return set
}

// All direct requirements precede any transitive ones. The first path in
// breadth-first order fixes each plugin's reason, even for a cycle.
fn required_states(index map[string]Plugin, plan Plan, denied map[string]bool) (map[string]State, []Problem) {
	mut required := map[string]State{}
	mut facets := map[string][]string{}
	mut queue := []string{}
	for base in plan.base {
		if base.name in required { continue }
		required[base.name] = State{ name: base.name, on: true, source: 'base' }
		facets[base.name] = base.facets.clone()
		queue << base.name
	}
	for name in plan.required {
		if name in required { continue }
		required[name] = State{ name: name, on: true, source: 'admin' }
		queue << name
	}
	mut problems := []Problem{}
	for at := 0; at < queue.len; at++ {
		name := queue[at]
		mut reason := ''
		why := required[name]
		check := contracts.plugin_requirement(name in denied, name in index, why.source == 'admin',
			index[name].layer in ['own', 'shared'])
		if check == 1 {
			reason = 'denied'
		} else if check == 2 {
			reason = 'missing'
		} else {
			for facet in facets[name] {
				if facet !in index[name].facets {
					reason = facet
					break
				}
			}
		}
		if reason != '' {
			problems << Problem{ kind: 'discovery', plugin: name, reason: reason }
			continue
		}
		seed := if why.source == 'required_by' { why.seed } else { name }
		for dependency in index[name].requires {
			if dependency in required { continue }
			required[dependency] = State{
				name:   dependency
				on:     true
				source: 'required_by'
				parent: name
				seed:   seed
			}
			queue << dependency
		}
	}
	return required, problems
}

// A named switch can always agree with a lock. A free switch may change
// in either direction, and can join a proposal for its neighbors.
fn (state State) refusal(on bool) string {
	if state.on == on { return '' }
	if state.source in ['base', 'admin', 'required_by'] { return 'required' }
	if state.source in ['denied', 'always', 'file'] { return 'locked' }
	return ''
}

fn blocker(name string, parents map[string]string, reason string) Problem {
	mut through := []string{}
	mut root := name
	for parents[root] != '' {
		through << root
		root = parents[root]
	}
	through.reverse_in_place()
	return Problem{ kind: 'blocked', plugin: root, through: through, reason: reason }
}

// Turning on follows requirements. Turning off follows dependents, in
// manifest order. Visit a neighbor even if it already has the desired
// value, but stop that branch at a lock or a missing dependency.
fn proposal(plugins []Plugin, states map[string]State, plan Plan) ([]string, []Problem) {
	mut parents := map[string]string{}
	mut queue := []string{}
	mut problems := []Problem{}
	for name in plan.plugins {
		if name in parents { continue }
		parents[name] = ''
		if name !in states {
			problems << Problem{ kind: 'unknown', plugin: name }
		} else {
			queue << name
		}
	}
	for name in queue {
		kind := states[name].refusal(plan.on)
		if kind != '' { problems << Problem{ kind: kind, plugin: name } }
	}
	if problems.len > 0 || plan.leave || queue.len == 0 { return []string{}, problems }
	mut edges := map[string][]string{}
	for plugin in plugins {
		for dependency in plugin.requires {
			if plan.on {
				edges[plugin.name] << dependency
			} else {
				edges[dependency] << plugin.name
			}
		}
	}
	mut also := []string{}
	for at := 0; at < queue.len; at++ {
		name := queue[at]
		for next in edges[name] {
			if next in parents { continue }
			parents[next] = name
			state := states[next] or {
				problems << blocker(next, parents, 'missing')
				continue
			}
			kind := state.refusal(plan.on)
			if kind != '' {
				reason := if state.source == 'denied' { 'denied' } else { kind }
				problems << blocker(next, parents, reason)
				continue
			}
			if state.on != plan.on { also << next }
			queue << next
		}
	}
	if problems.len > 0 { return []string{}, problems }
	also.sort()
	return also, problems
}

const switch_sources = ['required', 'denied', 'always', 'file', 'app', 'default']

fn index_plugins(plugins []Plugin) map[string]Plugin {
	mut index := map[string]Plugin{}
	for plugin in plugins { index[plugin.name] = plugin }
	return index
}

// Preview the current switches and any extra changes a request needs.
// No manifests are evaluated and no state is changed.
pub fn preview(plugins []Plugin, plan Plan) Preview {
	index := index_plugins(plugins)
	denied := membership(plan.deny)
	required, failures := required_states(index, plan, denied)
	if failures.len > 0 { return Preview{ problems: failures } }
	file_on := membership(plan.file_on)
	file_off := membership(plan.file_off)
	mut states := map[string]State{}
	mut ordered := []State{cap: plugins.len}
	for plugin in plugins {
		name := plugin.name
		source := switch_sources[contracts.plugin_source(name in required, name in denied, name == 'pi.backup',
			name in file_on, name in file_off, name in plan.switches)]
		state := if source == 'required' {
			required[name]
		} else {
			on := match source {
				'always' { true }
				'file' { name in file_on }
				'app' { plan.switches[name] }
				'default' { plugin.default_on }
				else { false }
			}
			State{ name: name, on: on, source: source }
		}
		states[name] = state
		ordered << state
	}
	also, problems := proposal(plugins, states, plan)
	return Preview{ states: ordered, also: also, problems: problems }
}
