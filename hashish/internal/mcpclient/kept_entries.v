module mcpclient

// Pi pi-file-config.ts and file-entries.ts (MIT, docs/vroom/PI-LICENSE).
// Separate from agent files. A typed program is an exact lookup key
// in a trusted registry. Nothing here reads a file or starts a process.
import hashish.internal.contracts
import hashish.internal.model
import json2

pub struct KeptInput {
pub:
	text       string
	absent     bool
	unreadable bool
}

pub fn (_ KeptInput) str() string { return '[private MCP configuration]' }

struct KeptEntry {
	kind      string
	reason    string
	transport Transport
	ignored   []string
}

fn (_ KeptEntry) str() string { return '[private MCP entry]' }

struct KeptLayer {
	read    bool
	entries map[string]KeptEntry
}

@[noinit]
pub struct KeptFiles {
	generation i64
	local      KeptLayer
	admin      KeptLayer
}

pub fn (_ KeptFiles) str() string { return '[private MCP layers]' }

pub struct KeptReport {
pub:
	layer   string
	kind    string
	reason  string
	ignored []string
	life    string
}

fn kept_reject(reason string) KeptEntry {
	return KeptEntry{kind: 'refused', reason: reason}
}

fn kept_variable(s string) bool {
	_, tail := s.split_once(r'${') or { return false }
	return tail.contains('}')
}

fn kept_fields(name string, fields map[string]json2.Any) string {
	if 'enabled' in fields && model.field(fields, 'enabled') !is bool { return 'enabled' }
	if name.len !in 1 .. 201 || !name.bytes().all(it.is_alnum() || it in [45, 95]) { return 'name' }
	for key in ['headers', 'oauth', 'auth', 'env', 'runOn', 'shared'] {
		if key in fields { return key }
	}
	if 'protocol' in fields && model.str_field(fields, 'protocol') !in ['auto', '2026-07-28'] {
		return 'protocol'
	}
	if 'description' in fields && model.field(fields, 'description') !is string { return 'description' }
	if 'timeout' in fields {
		n := model.field(fields, 'timeout')
		if n is string || !(n.f64() > 0) { return 'timeout' }
	}
	if 'type' in fields && model.field(fields, 'type') !is string { return 'transport' }
	return ''
}

fn kept_transport(fields map[string]json2.Any) !Transport {
	kind := model.str_field(fields, 'type')
	url := model.field(fields, 'url')
	if url is string && ('type' !in fields || kind in ['http', 'streamable-http']) {
		if kept_variable(url) { return error('variable') }
		// Inspect just the authority. A query or a path can contain '@'.
		authority := url.all_after('://').all_before('/').all_before('?').all_before('#')
		if authority.contains('@') { return error('credentials') }
		if url.contains('\\') || url != draft_trim(url) || url.bytes().any(it < 32 || it == 127) {
			return error('address')
		}
		return TransportDraft{url: url}.checked() or { return error('address') }
	}
	if ('type' in fields && kind != 'stdio') || model.field(fields, 'command') !is string {
		return error('transport')
	}
	command := model.str_field(fields, 'command')
	if kept_variable(command) { return error('variable') }
	if command.len !in 1 .. 4097 || command.bytes().any(it < 32 || it == 127) { return error('command') }
	mut args := []string{}
	if 'args' in fields {
		items := model.field(fields, 'args')
		if items !is []json2.Any || items.as_array().len > 256 { return error('args') }
		for raw in items.as_array() {
			if raw !is string { return error('args') }
			arg := raw.str()
			if arg.len > 4096 || arg.contains('\x00') { return error('args') }
			if kept_variable(arg) { return error('variable') }
			args << arg
		}
	}
	folder := model.str_field(fields, 'cwd')
	if 'cwd' in fields {
		if kept_variable(folder) { return error('variable') }
		if folder.len > 4096 || folder.contains('\x00') || root_size(folder) == 0 { return error('folder') }
	}
	return Transport{kind: 'stdio', command: command, args: args, folder: folder}
}

fn kept_entry(name string, raw json2.Any) KeptEntry {
	is_object := raw is map[string]json2.Any
	item := if is_object { raw.as_map() } else { map[string]json2.Any{} }
	off := model.field(item, 'enabled') == json2.Any(false)
	reason := if !is_object { 'object' } else if off { '' } else { kept_fields(name, item) }
	match contracts.mcp_keeper_entry(is_object, off, reason == '') {
		0 { return kept_reject(reason) }
		1 { return KeptEntry{kind: 'disabled'} }
		else {}
	}
	t := kept_transport(item) or { return kept_reject(err.msg()) }
	return KeptEntry{kind: 'server', transport: t, ignored: ['timeout', 'protocol'].filter(it in item)}
}

fn kept_layer(input KeptInput) KeptLayer {
	if input.unreadable || (input.absent && input.text != '') { return KeptLayer{} }
	if input.absent { return KeptLayer{read: true} }
	// Blank and truncated files must not turn into deletions.
	if input.text.len > 262144 || input.text.trim_string_left('\ufeff').trim_space() == '' { return KeptLayer{} }
	entries := file_entries(input.text) or { return KeptLayer{} }
	mut result := map[string]KeptEntry{}
	for name, raw in entries { result[name] = kept_entry(name, raw) }
	return KeptLayer{true, result}
}

pub fn kept_files(generation i64, local KeptInput, admin KeptInput) !KeptFiles {
	if generation <= 0 { return error(refused) }
	return KeptFiles{generation, kept_layer(local), kept_layer(admin)}
}

fn (f KeptFiles) resolve_entry(name string) (string, KeptEntry) {
	selection := contracts.mcp_keeper_layer(f.admin.read, name in f.admin.entries,
		f.local.read, name in f.local.entries)
	match selection {
		3 { return 'admin', f.admin.entries[name] }
		2 { return 'local', f.local.entries[name] }
		1 { return '', KeptEntry{kind: 'absent'} }
		else { return '', KeptEntry{kind: 'hold', reason: 'unreadable'} }
	}
}

pub fn (f KeptFiles) report(name string) KeptReport {
	layer, entry := f.resolve_entry(name)
	return KeptReport{layer: layer, kind: entry.kind, reason: entry.reason, ignored: entry.ignored.clone()}
}
