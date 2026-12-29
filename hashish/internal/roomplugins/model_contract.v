module roomplugins

import hashish.internal.contracts

// Discovery metadata for the model-tools kind. It grants no access.
// Keep the displayed minimum roles derived from the actual broker rules.
pub struct ModelRights {
pub:
	people string
	agents string
}

pub struct ModelTick {
pub:
	name     string
	gives    []string
	audience string
	people   string
	agents   string
}

pub struct ModelToolSpec {
pub:
	name     string
	version  int
	override bool
	state    []string
	methods  []string
	events   []string
	seed     string
	off      []string
	create   ModelRights
	ticks    []ModelTick
}

fn minimum_role(op int, agent bool) string {
	for i, name in ['viewer', 'participant', 'editor', 'admin'] {
		if contracts.tool_family_access(op, i + 1, agent, true, true, false, true, true) {
			return name
		}
	}
	return ''
}

pub fn model_tool_spec() ModelToolSpec {
	read := minimum_role(1, false)
	use_role := minimum_role(5, true)
	return ModelToolSpec{
		name:     model_family
		version:  1
		override: true
		state:    ['disabled', 'name']
		methods:  ['switchTool']
		seed:     'Model tools'
		create:   ModelRights{minimum_role(2, false), minimum_role(2, true)}
		ticks:    [
			ModelTick{'edit', ['read', 'switchTool'], 'all', minimum_role(3, false), minimum_role(3, true)},
			ModelTick{'read', ['disabled'], 'all', read, minimum_role(1, true)},
			ModelTick{'use', ['read'], 'agents', use_role, use_role},
		]
	}
}
