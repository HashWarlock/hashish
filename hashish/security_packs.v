module hashish

import json2
import net.urllib
import os

// Only data can be plugged into the security agent. There is no path, network
// transport or executable supplied by a workflow caller or by a control.
const builtin_authorities = ['nist', 'nsa', 'cisa', 'dod', 'ietf']

fn builtin_pack(id string) !string {
	return match id {
		'nist' { $embed_file('@VMODROOT/security/packs/nist.json').to_string() }
		'nsa' { $embed_file('@VMODROOT/security/packs/nsa.json').to_string() }
		'cisa' { $embed_file('@VMODROOT/security/packs/cisa.json').to_string() }
		'dod' { $embed_file('@VMODROOT/security/packs/dod.json').to_string() }
		'ietf' { $embed_file('@VMODROOT/security/packs/ietf.json').to_string() }
		else { return error('Unknown built-in security pack') }
	}
}

fn pack_source(root string, key string) !string {
	id := key.all_after_first(':')
	if !plan_id(id) { return error('Invalid security pack ID') }
	if key == 'builtin:' + id { return builtin_pack(id)! }
	if key != 'local:' + id || id in builtin_authorities {
		return error('Unknown or reserved security pack')
	}
	file := local(root, 'security/packs/' + id + '.json')!
	info := os.lstat(file)!
	if info.get_filetype() != .regular || info.nlink > 1 || os.file_size(file) > 262144 {
		return error('Expected a regular, unlinked security pack up to 256 KiB')
	}
	return os.read_file(file)!
}

fn check_citation(link string) ! {
	if !link.starts_with('https://') || link.contains_any('\\') || link.bytes().any(it <= 32 || it >= 127) {
		return error('Expected an HTTPS citation')
	}
	parsed := urllib.parse(link)!
	if parsed.host == '' || link[8..].all_before('/').contains('@') {
		return error('Invalid citation authority')
	}
}

fn validate_pack(id string, pack map[string]json2.Any) ! {
	schema := catalog_schema($embed_file('@VMODROOT/schemas/security-pack.schema.json').to_string())!
	schema.validate(pack, 'security pack ' + id)!
	if str_field(pack, 'id') != id { return error('Security pack identity mismatch') }
	controls := field(pack, 'controls').as_array()
	if controls.len !in 1 .. 129 { return error('Expected 1 to 128 security controls') }
	mut seen_controls := map[string]bool{}
	mut seen_rules := map[string]bool{}
	for raw in controls {
		control := raw.as_map()
		cid := str_field(control, 'id')
		if !plan_id(cid) || cid in seen_controls { return error('Duplicate or invalid control ID') }
		seen_controls[cid] = true
		check_citation(str_field(control, 'url'))!
		rules := field(control, 'rules').as_array()
		if rules.len == 0 { return error('Control has no rules') }
		for item in rules {
			rule := item.as_map()
			rid := str_field(rule, 'id')
			if !plan_id(rid) || rid in seen_rules || seen_rules.len >= 256 {
				return error('Duplicate, invalid or excess rule ID')
			}
			seen_rules[rid] = true
			if !plan_id(str_field(rule, 'outcome')) { return error('Invalid rule outcome') }
			predicate := field(rule, 'check').as_map()
			if str_field(predicate, 'op') == 'recordedSteps' {
				if predicate.len != 2 || str_field(predicate, 'path') != '$' || str_field(rule, 'kind') != 'exit' {
					return error('Prior step verification requires an exit node')
				}
			} else if str_field(predicate, 'op') in ['evidenceMatch', 'pageMatch'] {
				if predicate.len != 2 || str_field(predicate, 'path') != '$'
					|| str_field(rule, 'kind') !in ['agent', 'output']
					|| (str_field(predicate, 'op') == 'pageMatch' && str_field(rule, 'kind') != 'output') {
					return error('Evidence checks require an agent or output record')
				}
			} else {
				validate_outcome_check(predicate) or { return error('Invalid check in ' + id + '.' + rid) }
			}
		}
	}
}

fn load_packs(root string, registry map[string]json2.Any) !map[string]json2.Any {
	keys := string_list(registry, 'securityPacks')
	active := field(registry, 'workflows').as_map().len > 0
	if keys.len > 16 || (active && keys.len == 0) || (!active && keys.len > 0) {
		return error('Workflows require 1 to 16 security packs. Omit packs when no workflows are defined.')
	}
	mut packs := map[string]json2.Any{}
	for key in keys {
		id := key.all_after_first(':')
		source := pack_source(root, key)!
		if source.len > 262144 { return error('Oversized security pack') }
		pack := object_from(source, key)!
		validate_pack(id, pack)!
		packs[key] = pack
	}
	return packs
}
