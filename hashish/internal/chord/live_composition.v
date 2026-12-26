module chord

import hashish.internal.contracts
import hashish.internal.model { field, parse_json, sorted_keys, str_field }
import json2

fn (mut g LiveGraph) registry_failure(mut n LiveNode, name string) {
	if contracts.registry_episode(n.reported, true) {
		g.report({
			'kind':     json2.Any('registry_failed')
			'registry': name
		})
	}
	n.reported = true
}

fn (mut g LiveGraph) registry_value(mut n LiveNode, depth int) !string {
	mut r := n.record or { return error(live_invalid) }
	if r.version == 0 { return error('Registry unavailable') }
	if n.kind == .mapping { return g.map_registry(mut n, r, depth)! }
	return g.compose_registry(mut n, mut r, depth)!
}

fn (mut g LiveGraph) map_registry(mut n LiveNode, r &RegistryRecord, depth int) !string {
	route := contracts.registry_version(r.version, n.version, n.version in r.down)
	if route == 0 { return error('Registry contract mismatch') }
	parent := g.resolve(r.id, depth + 1)!
	if parent.failed && parent.value == '' { return error(live_invalid) }
	mut value := parent.value
	if route == 2 && value == n.mapped_from {
		value = n.value
	} else if route == 2 {
		if value == n.mapping_failure { return error(live_invalid) }
		n.mapping_failure = value
		n.failure_origins = parent.origins.clone()
		adapter := r.down[n.version]!
		g.projections++
		adapted := adapter(parse_json(value)!) or {
			g.registry_failure(mut n, r.name)
			return error(live_invalid)
		}
		value = live_json(adapted) or {
			g.registry_failure(mut n, r.name)
			return error(live_invalid)
		}
		n.mapped_from = parent.value
	}
	n.mapping_failure = ''
	n.failure_origins.clear()
	n.reported = false
	n.origins = parent.origins.clone()
	if parent.failed {
		n.value = value
		return error(live_invalid)
	}
	return value
}

fn (mut g LiveGraph) omit(mut entry RegistryEntry, registry string, kind string) {
	if contracts.registry_episode(entry.out == kind, true) {
		mut event := {
			'kind':     json2.Any(kind)
			'registry': registry
			'plugin':   entry.plugin
		}
		if entry.object_type != '' { event['type'] = entry.object_type }
		if kind == 'contribution_refused' { event['version'] = entry.version }
		g.report(event)
	}
	entry.out = kind
	entry.from = ''
	entry.adapted = ''
	entry.adapted_origins.clear()
}

fn (mut g LiveGraph) entry_value(mut entry RegistryEntry, r &RegistryRecord, route int,
	depth int) !string {
	mut text := entry.raw
	if entry.source > 0 {
		source := g.resolve(entry.source, depth + 1)!
		if source.failed { return error(live_invalid) }
		text = source.value
	}
	if route == 1 { return text }
	if entry.from != text {
		adapter := r.up[entry.version]!
		g.adapts++
		new_value := adapter(parse_json(text)!)!
		entry.adapted = live_json(new_value)!
		entry.from = text
	}
	if entry.source > 0 { entry.adapted_origins = g.nodes[entry.source]!.origins.clone() }
	return entry.adapted
}

fn (mut g LiveGraph) compose_registry(mut n LiveNode, mut r RegistryRecord, depth int) !string {
	mut signature := []string{}
	mut table := []json2.Any{}
	mut origins := {
		r.lifetime: true
	}
	mut remaining := 1048576
	for identity in sorted_keys(r.entries.keys()) {
		mut entry := r.entries[identity]!
		route := contracts.registry_version(r.version, entry.version, entry.version in r.up)
		if route == 0 {
			g.omit(mut entry, r.name, 'contribution_refused')
			continue
		}
		text := g.entry_value(mut entry, r, route, depth) or {
			g.omit(mut entry, r.name, 'contribution_failed')
			continue
		}
		entry.out = ''
		remaining -= text.len
		if remaining < 0 {
			r.attempt.clear()
			g.registry_failure(mut n, r.name)
			return error(live_invalid)
		}
		signature << entry.owner.str()
		signature << text
		origins[entry.owner] = true
		if entry.source > 0 {
			input := g.nodes[entry.source]!
			for id, _ in input.origins { origins[id] = true }
		}
		mut row := {
			'plugin':  json2.Any(entry.plugin)
			'version': entry.version
			'value':   parse_json(text)!
		}
		if entry.object_type != '' { row['type'] = entry.object_type }
		table << json2.Any(row)
	}
	if r.signature == signature && r.attempt == origins {
		if n.failed { return error(live_invalid) }
		return n.value
	}
	r.signature = signature.clone()
	r.attempt = origins.clone()
	g.composes++
	mut conflicts := []map[string]json2.Any{}
	value := if compose := r.compose {
		compose(table) or {
			g.registry_failure(mut n, r.name)
			return error(live_invalid)
		}
	} else {
		registry_index(r, table, mut conflicts) or {
			g.registry_failure(mut n, r.name)
			return error(live_invalid)
		}
	}
	text := live_json(value) or {
		g.registry_failure(mut n, r.name)
		return error(live_invalid)
	}
	mut now := map[string]bool{}
	for event in conflicts {
		fingerprint := live_json(event)!
		if fingerprint in now { continue }
		if contracts.registry_episode(fingerprint in r.conflicts, true) { g.report(event) }
		now[fingerprint] = true
	}
	r.conflicts = now.clone()
	n.reported = false
	n.origins = origins.clone()
	return text
}

struct RankedItem {
	rank     i64
	position int
	item     json2.Any
}

fn registry_item(row map[string]json2.Any, value json2.Any) json2.Any {
	mut result := {
		'plugin': field(row, 'plugin')
		'value':  value
	}
	if 'type' in row { result['type'] = field(row, 'type') }
	return result
}

// JavaScript Object.entries puts canonical array-index keys first.
fn registry_keys(obj map[string]json2.Any) []string {
	mut indexes := []u64{}
	mut rest := []string{}
	for name, _ in obj {
		i := name.u64()
		if i < 4294967295 && i.str() == name {
			indexes << i
		} else {
			rest << name
		}
	}
	indexes.sort()
	mut names := indexes.map(it.str())
	names << rest
	return names
}

fn registry_index(r &RegistryRecord, table []json2.Any, mut conflicts []map[string]json2.Any) !json2.Any {
	mut remaining := live_limit
	mut taken := map[string]string{}
	mut keys := []json2.Any{}
	mut ranked := []RankedItem{}
	for entry in table {
		row := entry.as_map()
		raw := field(row, 'value')
		if raw !is map[string]json2.Any { return error(live_invalid) }
		value := raw.as_map()
		plugin := str_field(row, 'plugin')
		if r.keys != '' && r.keys in value {
			items := field(value, r.keys)
			if items !is map[string]json2.Any { return error(live_invalid) }
			obj := items.as_map()
			remaining -= obj.len
			if remaining < 0 { return error(live_invalid) }
			contributor := r.entries[plugin + '\x00' + str_field(row, 'type')]!
			route := contracts.registry_version(r.version, contributor.version, contributor.version in r.up)
			for key in registry_keys(obj) {
				if !contracts.registry_take(key in taken, route, contributor.out != '') {
					if key !in taken { return error(live_invalid) }
					conflicts << {
						'kind':     json2.Any('registry_conflict')
						'registry': r.name
						'message':  '"${key}" is contributed twice'
						'plugins':  [json2.Any(taken[key]!), json2.Any(plugin)]
					}
					continue
				}
				taken[key] = plugin
				keys << json2.Any([json2.Any(key), registry_item(row, obj[key]!)])
			}
		}
		if r.items != '' && r.items in value {
			items := field(value, r.items)
			if items !is []json2.Any { return error(live_invalid) }
			remaining -= items.as_array().len
			if remaining < 0 { return error(live_invalid) }
			for item in items.as_array() {
				mut order := i64(0)
				if r.order != '' {
					if item !is map[string]json2.Any { return error(live_invalid) }
					priority := field(item.as_map(), r.order)
					match priority {
						int, i8, i16, i32, i64, u8, u16, u32, u64, f32, f64 {
							x := priority.f64()
							if x < -9007199254740991.0 || x > 9007199254740991.0
								|| f64(i64(x)) != x {
								return error(live_invalid)
							}
							order = i64(x)
						}
						else { return error(live_invalid) }
					}
				}
				ranked << RankedItem{order, ranked.len, registry_item(row, item)}
			}
		}
	}
	if r.order != '' {
		ranked.sort_with_compare(fn (a &RankedItem, b &RankedItem) int {
			if a.rank == b.rank { return a.position - b.position }
			return if a.rank < b.rank { -1 } else { 1 }
		})
	}
	return {
		'table':   json2.Any(table)
		'keyed':   keys
		'ordered': ranked.map(it.item)
	}
}
