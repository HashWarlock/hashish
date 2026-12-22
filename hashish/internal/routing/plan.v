module routing

import hashish.internal.broker { Broker }
import hashish.internal.contracts
import hashish.internal.model { field, plan_id, str_field, string_list }
import hashish.internal.schema { schema_type }
import hashish.internal.security { outcome_integer }
import json2

// Each source owns one ordered switch. A target has one incoming message,
// whose keys and types are fixed by the target's approved skill bindings.
pub struct Edge {
pub:
	id        string
	source    string
	target    string
	bindings  map[string]string
	fields    map[string]json2.Any
	agent     string
	skill     string
	condition Condition
}

struct Condition {
	key      string
	op       string
	kind     string
	expected json2.Any
	fallback bool
}

struct Group {
	edges   []Edge
	targets u32
}

pub struct Table {
	bits     map[string]u32
	all      u32
	workers  u32
	targets  u32
	optional u32
	groups   map[string]Group
pub:
	active int
}

fn condition(spec map[string]json2.Any, types map[string]json2.Any) !Condition {
	if 'default' in spec {
		flag := field(spec, 'default')
		if flag !is bool || !flag.bool() || 'when' in spec {
			return error('Expected an explicit default edge')
		}
		return Condition{ fallback: true }
	}
	if 'when' !in spec { return Condition{} }
	raw := field(spec, 'when')
	if raw !is map[string]json2.Any || raw.as_map().len != 3 {
		return error('Invalid edge condition')
	}
	check := raw.as_map()
	key := str_field(check, 'field')
	op := str_field(check, 'op')
	expected := field(check, 'value')
	kind := str_field(types, key)
	typed := if kind == 'integer' { outcome_integer(expected) } else { schema_type(expected, kind) }
	if kind !in ['string', 'boolean', 'integer'] || op !in ['equals', 'atLeast']
		|| !contracts.exit_type_allowed(op, kind, typed) {
		return error('Invalid or incompatible edge condition')
	}
	return Condition{key, op, kind, expected, false}
}

fn compile_edge(b Broker, raw json2.Any, nodes map[string]map[string]json2.Any,
	typed map[string]map[string]json2.Any) !Edge {
	spec := raw.as_map()
	id := str_field(spec, 'id')
	source := str_field(spec, 'from')
	target := str_field(spec, 'to')
	message := field(spec, 'message')
	if raw !is map[string]json2.Any || !plan_id(id)
		|| spec.keys().any(it !in ['id', 'from', 'to', 'message', 'when', 'default'])
		|| source !in typed || target !in nodes || source == target
		|| message !is map[string]json2.Any || message.as_map().len == 0 {
		return error('Invalid workflow edge')
	}
	node := nodes[target]
	if str_field(node, 'kind') != 'agent' || source !in string_list(node, 'needs') {
		return error('Edge must follow a direct dependency into a worker')
	}
	agent := str_field(node, 'agent')
	name := str_field(node, 'skill')
	skill := b.skills[name] or { return error('Unknown edge destination skill') }
	properties := field(skill.input_schema(), 'properties').as_map()
	args := field(node, 'args')
	if args !is map[string]json2.Any || args.as_map().len != message.as_map().len {
		return error('Edge must supply exactly the destination bindings')
	}
	types := typed[source]
	mut bindings := map[string]string{}
	mut fields := map[string]json2.Any{}
	for key, value in message.as_map() {
		path := str_field(args.as_map(), key)
		member := path.all_after('.')
		prop := properties[key] or { return error('Unknown edge destination field') }
		kind := str_field(prop.as_map(), 'type')
		if value !is string || value.str() != path || path != source + '.' + member
			|| member !in types || str_field(types, member) != kind {
			return error('Edge must map declared source fields to matching worker arguments')
		}
		bindings[key] = member
		fields[key] = kind
	}
	return Edge{id, source, target, bindings, fields, agent, name, condition(spec, types)!}
}

// Only the output join may consume mutually exclusive targets. This preserves
// the original meaning of needs on every other node, including the exit.
pub fn compile(b Broker, edges []json2.Any, nodes map[string]map[string]json2.Any,
	typed map[string]map[string]json2.Any, bits map[string]u32, workers u32) !Table {
	mut ids := map[string]bool{}
	mut grouped := map[string][]Edge{}
	mut targets := u32(0)
	mut all := u32(0)
	for _, bit in bits { all |= bit }
	for raw in edges {
		edge := compile_edge(b, raw, nodes, typed)!
		bit := bits[edge.target]
		if edge.id in ids || (targets & bit) != 0 {
			return error('Duplicate edge ID or destination')
		}
		ids[edge.id] = true
		targets |= bit
		grouped[edge.source] << edge
	}
	mut groups := map[string]Group{}
	mut optional := u32(0)
	mut active := nodes.len
	for source, cases in grouped {
		mut mask := u32(0)
		for index, edge in cases {
			if edge.condition.key == '' {
				if edge.condition.fallback {
					if index == 0 || index != cases.len - 1 {
						return error('Default edge must follow all cases')
					}
				} else if cases.len != 1 {
					return error('Unconditional edge must be the only edge from its source')
				}
			}
			mask |= bits[edge.target]
		}
		groups[source] = Group{cases, mask}
		if cases.len > 1 {
			optional |= mask
			active -= cases.len - 1
		}
	}
	if optional != 0 {
		for _, node in nodes {
			if str_field(node, 'kind') == 'output' { continue }
			if string_list(node, 'needs').any((bits[it] & optional) != 0) {
				return error('Only the output may depend on a conditional branch')
			}
		}
	}
	return Table{bits, all, workers, targets, optional, groups, active}
}

// A projection is either an ordinary required binding or exactly one
// binding per alternative in a single switch. Never try a second path
// because the selected worker produced a missing or invalid value.
pub fn (t Table) check_projection(paths []string) ! {
	if paths.len == 1 && (t.bits[paths[0].all_before('.')] & t.optional) == 0 {
		return
	}
	mut sources := u32(0)
	for path in paths {
		bit := t.bits[path.all_before('.')]
		if bit == 0 || (sources & bit) != 0 {
			return error('Unknown or duplicate branch in output')
		}
		sources |= bit
	}
	for _, group in t.groups {
		if paths.len > 1 && group.targets == sources { return }
	}
	return error('Branch output needs exactly one path for each alternative')
}
