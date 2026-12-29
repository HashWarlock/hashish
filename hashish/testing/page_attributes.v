module testing

import hashish.internal.contracts
import hashish.internal.model
import json2

// Restrict observations to public fixture data. The adapter installs
// one fixed observer on future documents. No caller supplies script.
fn fixture_attribute(name string) bool {
	return name.len in 6 .. 65 && name.starts_with('data-')
		&& name[5..].bytes().all((it >= 97 && it <= 122) || it.is_digit() || it == 45)
}

pub fn (b Browser) record_attribute(name string) ! {
	t := b.begin('record_attribute', fixture_attribute(name), 1)!
	defer { t.end(false, true) }
	if t.send('record_attribute', name, '')! != '' { return error(page_unavailable) }
}

pub fn (b Browser) attribute_values(name string) ![]string {
	t := b.begin('attribute_values', fixture_attribute(name), 1)!
	defer { t.end(false, true) }
	text := t.send('attribute_values', name, '')!
	value := model.parse_json(text) or { return error(page_unavailable) }
	if value !is []json2.Any || value.as_array().len > 256 { return error(page_unavailable) }
	mut result := []string{}
	for item in value.as_array() {
		if item !is string { return error(page_unavailable) }
		current := item.str()
		if !contracts.world_attribute(!current.contains_u8(0), value.as_array().len,
			current.len, current !in result) { return error(page_unavailable) }
		result << current
	}
	return result
}
