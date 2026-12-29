module roomregistry

import hashish.internal.contracts

fn valid_id(id string) bool {
	return id.len in 1 .. 257 && id.bytes().all(it.is_digit() || (it >= 97 && it <= 122)
		|| it in [45, 46, 47, 64, 95])
}

fn valid_owner(owner Owner) bool {
	return valid_id(owner.plugin) && (owner.object_type == '' || valid_id(owner.object_type))
}

fn valid_items(kind Kind, items []Item) bool {
	if items.len > 64 { return false }
	list := kind in [.config_files, .worker_refusals, .commands, .components, .thing_pages,
		.workspace_pages, .interface_headings, .request_views, .request_types, .person_views,
		.group_views, .modal_routes, .pi_settings, .page_holds, .make_elsewhere]
	keyed := (list && kind != .page_holds) || kind == .server_commands
	if !list && items.len != 1 { return false }
	for item in items {
		if keyed != (item.key != '') || item.key.len > 128
			|| !item.key.bytes().all(it.is_alnum() || it in [45, 46, 47, 58, 64, 95]) {
			return false
		}
		if (item.replaces && kind != .components) || (item.signed_out && kind != .page_head_scripts)
			|| (item.order != 0 && kind != .pi_settings) {
			return false
		}
		if item.keys.len > 32 || (item.keys.len > 0 && kind != .commands)
			|| item.keys.any(it.len > 128 || it.contains_u8(0)) {
			return false
		}
		if kind == .worker_busy {
			if item.reference != '' || contracts.facet_busy(0, item.count) < 0 { return false }
		} else if item.count != 0 || (item.reference == '' && kind !in [.link_base, .key_log])
			|| item.reference.len > 256 || !item.reference.bytes().all(it >= 32 && it < 127) {
			return false
		}
		if kind == .page_connection && item.reference !in ['connecting', 'connected', 'waiting'] {
			return false
		}
	}
	return true
}

// The declaration still owns the command when a default shortcut is
// invalid. Report it only for the winning command, as the page facet does.
fn valid_binding(text string) bool {
	steps := text.fields()
	if steps.len !in 1 .. 3 { return false }
	for step in steps {
		pieces := step.to_lower().split('+')
		mut seen := []string{}
		for modifier in pieces[..pieces.len - 1] {
			if modifier !in ['mod', 'ctrl', 'alt', 'shift', 'super'] || modifier in seen {
				return false
			}
			seen << modifier
		}
		key := pieces.last()
		if key.len == 1 && (key[0].is_alnum() || "`-=[]\\;',./".contains_u8(key[0])) { continue }
		if key in ['escape', 'enter', 'tab', 'space', 'backspace', 'delete', 'insert', 'home',
			'end', 'pageup', 'pagedown', 'up', 'down', 'left', 'right', 'f1', 'f2', 'f3', 'f4',
			'f5', 'f6', 'f7', 'f8', 'f9', 'f10', 'f11', 'f12'] {
			continue
		}
		if key.len >= 3 && key.starts_with('[') && key.ends_with(']') && key[1].is_letter()
			&& key[1..key.len - 1].bytes().all(it.is_alnum()) {
			continue
		}
		return false
	}
	return true
}
