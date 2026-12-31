module mcpclient

// Pi MCP file-config and file-servers (MIT, docs/vroom/PI-LICENSE).
// The machine and project can select an exact registered peer. They
// have no authority to change a pin, pass process arguments, supply
// credentials or choose an alternate network destination.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import json2

pub struct FileSnapshot {
pub:
	machine        string
	project        string
	settings_known bool
	taken          []string
}

struct FileChoice {
	peer    Peer
	machine bool
	enabled bool
}

struct FileSelection {
mut:
	choices   []FileChoice
	overrides map[string]bool
	rejected  int
}

struct FilePlan {
	peers    []Peer
	rejected int
}

fn file_namespace(name string) string {
	mut word := []u8{}
	for c in name {
		if c.is_alnum() {
			word << c
		} else if word.len == 0 || word.last() != 95 {
			word << u8(95)
		}
	}
	return word.bytestr()
}

fn matches_entry(item map[string]json2.Any, peer Peer) bool {
	if item.keys().any(it !in ['type', 'url', 'command', 'enabled', 'description', 'protocol',
		'args']) {
		return false
	}
	if 'description' in item && model.field(item, 'description') !is string { return false }
	if 'enabled' in item && model.field(item, 'enabled') !is bool { return false }
	if 'protocol' in item && model.str_field(item, 'protocol') != 'auto' { return false }
	if 'type' in item && model.field(item, 'type') !is string { return false }
	kind := model.str_field(item, 'type')
	if peer.url != '' {
		return ('type' !in item || kind in ['http', 'streamable-http']) && 'command' !in item && 'args' !in item
			&& model.str_field(item, 'url') == peer.url
	}
	if 'args' in item {
		args := model.field(item, 'args')
		if args !is []json2.Any || args.as_array().len != 0 { return false }
	}
	return ('type' !in item || kind == 'stdio') && 'url' !in item && model.str_field(item, 'command') == peer.worker
}

fn file_entries(input string) !map[string]json2.Any {
	if input.len > 262144 { return error(refused) }
	text := input.trim_string_left('\ufeff').trim_space()
	if text == '' { return map[string]json2.Any{} }
	data := durable.mcp_file_object(text)!
	if 'mcpServers' !in data { return map[string]json2.Any{} }
	servers := model.field(data, 'mcpServers')
	if servers !is map[string]json2.Any || servers.as_map().len > 128 { return error(refused) }
	return servers.as_map()
}

fn (mut s FileSelection) layer(peers map[string]Peer, text string, machine bool) {
	entries := file_entries(text) or {
		s.rejected++
		return
	}
	for name, raw in entries {
		if raw !is map[string]json2.Any {
			s.rejected++
			continue
		}
		item := raw.as_map()
		if !machine && 'command' !in item && 'type' !in item && 'url' !in item {
			if !s.choices.any(it.machine && it.peer.name == name) || item.keys().any(it != 'enabled')
				|| ('enabled' in item && model.field(item, 'enabled') !is bool) {
				s.rejected++
			} else if 'enabled' in item {
				s.overrides[name] = model.field(item, 'enabled') == json2.Any(true)
			}
			continue
		}
		peer := peers[name] or {
			s.rejected++
			continue
		}
		key := file_namespace(name)
		if s.choices.any(file_namespace(it.peer.name) == key) || !matches_entry(item, peer) {
			s.rejected++
			continue
		}
		s.choices << FileChoice{peer, machine, model.field(item, 'enabled') != json2.Any(false)}
	}
}

// Disabled files are not parsed. A narrow or lost grant invalidates
// the complete previous catalog, including entries retained by name.
fn select_files(peers map[string]Peer, settings durable.McpFileSettings, files FileSnapshot) !FilePlan {
	if files.taken.len > 4096 { return error(refused) }
	mut s := FileSelection{}
	if settings.machine_file { s.layer(peers, files.machine, true) }
	if settings.project_file { s.layer(peers, files.project, false) }
	mut chosen := []Peer{}
	for entry in s.choices {
		p := entry.peer
		state := contracts.mcp_file_enabled(settings.machine_file, settings.project_file, entry.machine,
			entry.enabled, p.name in s.overrides, s.overrides[p.name])
		if contracts.mcp_file_peer(p.name in peers, state, p.url != '', files.settings_known, p.id in files.taken) {
			chosen << p
		}
	}
	return FilePlan{chosen, s.rejected}
}
