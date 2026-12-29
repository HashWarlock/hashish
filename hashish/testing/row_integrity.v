module testing

import hashish.internal.model { field, str_field, valid_digest }
import json2

fn (mut v PeopleView) remove_row_settings(id string) {
	v.docs.delete('opening/' + id)
	v.docs.delete('facts/' + id)
	for key in v.docs.keys() {
		if !key.starts_with('mark/') { continue }
		if doc := v.docs[key] {
			if str_field(doc.as_map(), 'row') == id { v.docs.delete(key) }
		}
	}
}

fn (v &PeopleView) validate_row_setting(key string, row map[string]json2.Any) ! {
	id := str_field(row, 'row')
	kind := str_field(row, 'kind')
	fingerprint := str_field(row, 'fingerprint')
	match key.all_before('/') {
		'home' {
			if key != 'home' || row.len != 1 || !app_identifier(str_field(row, 'app')) {
				return error(unavailable)
			}
		}
		'opening' {
			at := str_field(row, 'workspace')
			raw := field(row, 'opensWith')
			if row.len != 2 || key != 'opening/' + at || !v.known(at) || 'opensWith' !in row || open_target(raw)! != raw {
				return error(unavailable)
			}
		}
		'mark' {
			subject := str_field(row, 'person')
			mark := str_field(row, 'mark')
			value := field(row, 'value')
			if row.len != 4 || key != mark_key(subject, id, mark) || 'person/' + subject !in v.docs || !thing_text(mark) || mark.runes().len > 256 || v.row_kind(id) == '' || (value !is string && value !is bool && !scalar_value('number', value)) {
				return error(unavailable)
			}
		}
		'form' {
			version := people_time(field(row, 'version'))!
			if row.len != 3 || key != 'form/' + kind || kind !in summary_kinds || !valid_digest(fingerprint) || version < 1 || version > 2147483647 {
				return error(unavailable)
			}
		}
		'facts' {
			people_time(field(row, 'touchedAt'))!
			version := people_time(field(row, 'summaryVersion'))!
			value := field(row, 'summary')
			if row.len != 7 || key != 'facts/' + id || kind == '' || kind != v.row_kind(id) || str_field(row, 'attention') !in attention_values || 'summary' !in row || field(row, 'fingerprint') !is string {
				return error(unavailable)
			}
			if version == 0 {
				if fingerprint != '' || value != json2.Any(json2.null) { return error(unavailable) }
				return
			}
			form := v.row('form/' + kind)!
			latest := people_time(field(form, 'version'))!
			if version > latest || !valid_digest(fingerprint) || value !is map[string]json2.Any || (version == latest && str_field(form, 'fingerprint') != fingerprint) {
				return error(unavailable)
			}
		}
		else { return error(unavailable) }
	}
}
