module roomplugins

fn listed(name string, on bool, dependencies []string) Plugin {
	return Plugin{ name: name, default_on: on, requires: dependencies }
}

fn test_required_closure_seeds_before_walking_first_parent_cycles_and_self_edges() {
	plugins := [
		listed('pi.leaf', false, ['pi.base', 'pi.leaf']),
		listed('pi.left', false, ['pi.leaf']),
		listed('pi.right', false, ['pi.leaf']),
		Plugin{ name: 'pi.base', requires: ['pi.left', 'pi.right', 'pi.extra'], facets: ['server'] },
		listed('pi.extra', false, ['pi.right']),
	]
	result := preview(plugins, Plan{
		base:     [Base{'pi.base', ['server']}]
		required: ['pi.extra', 'pi.base', 'pi.extra']
		file_off: ['pi.base', 'pi.right']
		switches: {
			'pi.leaf': false
		}
	})
	assert result.problems.len == 0 && result.also.len == 0
	assert result.states == [
		State{'pi.leaf', true, 'required_by', 'pi.left', 'pi.base'},
		State{'pi.left', true, 'required_by', 'pi.base', 'pi.base'},
		State{'pi.right', true, 'required_by', 'pi.base', 'pi.base'},
		State{'pi.base', true, 'base', '', ''},
		State{'pi.extra', true, 'admin', '', ''},
	]
}

fn test_discovery_stops_failed_branches_and_reports_first_missing_facet() {
	plugins := [
		Plugin{ name: 'pi.runner', requires: ['pi.skipped'], facets: ['server'] },
		listed('pi.host', true, ['pi.missing', 'pi.denied']),
		listed('pi.denied', true, ['pi.skipped']),
	]
	result := preview(plugins, Plan{
		base:     [Base{'pi.runner', ['server', 'worker', 'web']}, Base{'pi.host', []}]
		required: ['pi.absent', 'pi.unlisted']
		deny:     ['pi.absent', 'pi.denied']
		plugins:  ['pi.unknown']
	})
	assert result.states.len == 0 && result.also.len == 0
	assert result.problems == [
		Problem{'discovery', 'pi.runner', [], 'worker'},
		Problem{'discovery', 'pi.absent', [], 'denied'},
		Problem{'discovery', 'pi.unlisted', [], 'missing'},
		Problem{'discovery', 'pi.missing', [], 'missing'},
		Problem{'discovery', 'pi.denied', [], 'denied'},
	]
}

fn test_switch_precedence_and_conflicting_file_entries() {
	plugins := [
		listed('pi.enabled', false, []),
		listed('pi.disabled', true, []),
		listed('pi.both', true, []),
		listed('pi.backup', false, []),
		listed('pi.blocked', true, []),
		listed('pi.defaults', false, ['pi.missing']),
	]
	result := preview(plugins, Plan{
		deny:     ['pi.blocked']
		file_on:  ['pi.enabled', 'pi.both', 'pi.blocked', 'pi.defaults']
		file_off: ['pi.disabled', 'pi.both', 'pi.backup', 'pi.defaults']
		switches: {
			'pi.enabled':  false
			'pi.disabled': true
			'pi.both':     false
			'pi.backup':   false
		}
	})
	assert result.problems.len == 0 && result.also.len == 0
	assert result.states == [
		State{'pi.enabled', true, 'file', '', ''},
		State{'pi.disabled', false, 'file', '', ''},
		State{'pi.both', false, 'app', '', ''},
		State{'pi.backup', true, 'always', '', ''},
		State{'pi.blocked', false, 'denied', '', ''},
		State{'pi.defaults', false, 'default', '', ''},
	]
	assert preview(plugins, Plan{ deny: ['pi.backup'] }).states[3].source == 'denied'
	assert preview(plugins, Plan{ required: ['pi.backup'] }).states[3].source == 'admin'
}

fn test_named_refusals_are_unique_and_unknown_names_come_first() {
	plugins := [listed('pi.base', true, ['pi.dep']), listed('pi.dep', true, []),
		listed('pi.lock', true, [])]
	result := preview(plugins, Plan{
		required: ['pi.base']
		file_on:  ['pi.lock']
		plugins:  ['pi.dep', 'pi.lock', 'pi.lost', 'pi.dep', 'pi.lost']
		leave:    true
	})
	assert result.problems == [
		Problem{ kind: 'unknown', plugin: 'pi.lost' },
		Problem{ kind: 'required', plugin: 'pi.dep' },
		Problem{ kind: 'locked', plugin: 'pi.lock' },
	]
	assert result.states.len == 3 && result.also.len == 0
	denied := Plan{ deny: ['pi.lock'], plugins: ['pi.lock'] }
	assert preview(plugins, denied).problems.len == 0
	assert preview(plugins, Plan{ ...denied, on: true }).problems == [
		Problem{ kind: 'locked', plugin: 'pi.lock' },
	]
}

fn test_proposals_walk_through_on_and_off_plugins_and_never_change_state() {
	plugins := [
		listed('pi.z', true, ['pi.via']),
		listed('pi.a', true, ['pi.via']),
		listed('pi.via', false, ['pi.start']),
		listed('pi.start', true, []),
	]
	request := Plan{ plugins: ['pi.start'] }
	result := preview(plugins, request)
	assert result.also == ['pi.a', 'pi.z']
	assert result.problems.len == 0 && result.states[3].on
	assert preview(plugins, Plan{ ...request, leave: true }).also.len == 0
	retry := preview(plugins, Plan{ plugins: ['pi.start', 'pi.z', 'pi.a', 'pi.z'] })
	assert retry.also.len == 0 && retry.problems.len == 0
	on := preview(plugins, Plan{
		plugins:  ['pi.a']
		on:       true
		file_on:  ['pi.via']
		switches: {
			'pi.start': false
		}
	})
	assert on.also == ['pi.start'] && !on.states[3].on
	locked := preview(plugins, Plan{ ...request, file_on: ['pi.z'] })
	assert locked.also.len == 0
	assert locked.problems == [Problem{'blocked', 'pi.start', ['pi.via', 'pi.z'], 'locked'}]
}

fn test_blockers_keep_first_shortest_path_and_suppress_partial_proposals() {
	plugins := [
		listed('pi.first', false, ['pi.extra', 'pi.via', 'pi.lost']),
		listed('pi.second', false, ['pi.lock', 'pi.lost']),
		listed('pi.via', true, ['pi.lock', 'pi.denied']),
		listed('pi.lock', false, ['pi.skipped']),
		listed('pi.denied', false, ['pi.skipped']),
		listed('pi.extra', false, []),
	]
	plan := Plan{
		plugins:  ['pi.first', 'pi.second']
		on:       true
		deny:     ['pi.denied']
		file_off: ['pi.lock']
	}
	result := preview(plugins, plan)
	assert result.also.len == 0
	assert result.problems == [
		Problem{'blocked', 'pi.first', ['pi.lost'], 'missing'},
		Problem{'blocked', 'pi.second', ['pi.lock'], 'locked'},
		Problem{'blocked', 'pi.first', ['pi.via', 'pi.denied'], 'denied'},
	]
	assert preview(plugins, Plan{ ...plan, leave: true }).problems.len == 0
}

fn test_long_cycle_visits_each_dependency_and_dependent_once() {
	size := 2048
	mut plugins := []Plugin{cap: size}
	for i in 0 .. size {
		name := 'pi.p' + i.str()
		next := 'pi.p' + ((i + 1) % size).str()
		plugins << listed(name, i % 2 == 0, [next, name])
	}
	for on in [false, true] {
		result := preview(plugins, Plan{ plugins: ['pi.p0'], on: on })
		assert result.problems.len == 0
		assert result.also.len == if on { size / 2 } else { size / 2 - 1 }
	}
}
