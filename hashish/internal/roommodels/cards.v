module roommodels

// Pi model-tools/{model-cards.ts,images-card.tsx}. Labels and path chips
// are presentation data. They never grant a read or trigger a file lookup.
import hashish.internal.durable
import hashish.internal.model { field, parse_json, str_field }
import json2
import os

pub struct ImageChip {
pub:
	name    string
	path    string
	caption string
}

pub struct Card {
pub:
	title      string
	model      string
	standalone bool
	images     []ImageChip
}

fn saved_paths(subject json2.Any, output string) json2.Any {
	// Even an empty or malformed recorded selection is authoritative.
	// Falling back in that case could re-expose an omitted reference.
	if subject is map[string]json2.Any && 'images' in subject {
		return field(subject, 'images')
	}
	if output.len !in 1 .. 2097153 { return json2.null }
	old := parse_json(output) or { return json2.null }
	if old !is map[string]json2.Any { return json2.null }
	return field(old, 'images')
}

fn (w Worker) chips(subject json2.Any, output string) []ImageChip {
	mut result := []ImageChip{}
	if !os.is_abs_path(w.host.uploads) { return result }
	rows := saved_paths(subject, output)
	if rows !is []json2.Any || rows.as_array().len > 32 { return result }
	folder := os.join_path(w.host.uploads, w.scope.room)
	for entry in rows.as_array() {
		if entry !is map[string]json2.Any { continue }
		path := str_field(entry.as_map(), 'path')
		name := os.file_name(path)
		if name.len !in 14 .. 119 || !name[..8].bytes().all(it.is_hex_digit()) || name[8] != 45
			|| !name.bytes().all(it.is_alnum() || it in [45, 46, 95])
			|| os.file_ext(name) !in ['.png', '.jpg', '.webp', '.gif', '.bin']
			|| os.join_path(folder, name) != path {
			continue
		}
		result << ImageChip{name, path, 'Generated'}
	}
	return result
}

// The caller supplies only the authorized transcript entry. File access
// must separately check the session, current grants and file identity.
pub fn (w Worker) card(tool string, running bool, args json2.Any, subject json2.Any, output string) !Card {
	op := operation(tool)
	if op !in [1, 2, 3] || !w.held(tool) || !durable.bounded_code_payload(subject) {
		return error(unavailable)
	}
	row := if args is map[string]json2.Any { args.as_map() } else { map[string]json2.Any{} }
	if op == 1 {
		verb := if running { 'Listing' } else { 'Listed' }
		kind := str_field(row, 'type')
		title := if kind in ['classifier', 'image'] {
			verb + ' ' + kind + ' models'
		} else {
			verb + ' models'
		}
		return Card{ title: title }
	}
	provider := str_field(row, 'provider')
	if 'provider' in row && (!label(provider) || w.host.grant(provider) == '') {
		return error(unavailable)
	}
	verb := if op == 2 {
		if running { 'Classifying' } else { 'Classified' }
	} else {
		if running { 'Generating images' } else { 'Generated images' }
	}
	id := str_field(row, 'model')
	model_name := if model.valid_model_id(id) { id } else { '' }
	title := if model_name == '' { verb } else { verb + ' with ' + model_name }
	files := if op == 3 { w.chips(subject, output) } else { []ImageChip{} }
	return Card{title, model_name, op == 3, files}
}
