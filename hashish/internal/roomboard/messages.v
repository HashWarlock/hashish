module roomboard

// Text only. The trusted host can replace existing display strings, never
// define extra commands, executable translations or a new grant name.
import encoding.utf8
import hashish.internal.model { field, parse_json, str_field }
import strings

struct Label {
	kind   string
	format string
	one    string
}

@[noinit]
pub struct Messages {
	entries map[string]Label
}

pub fn messages(translations map[string]string) !Messages {
	raw := $embed_file('@VMODROOT/hashish/internal/roomboard/catalog.json').to_string()
	base := field(parse_json(raw)!.as_map(), 'labels').as_map()
	mut entries := map[string]Label{}
	for k, txt in translations {
		if k !in base || txt == '' || txt.len > 4096 || !utf8.validate_str(txt) || txt.contains('\x00') {
			return error(invalid)
		}
	}
	for k, v in base {
		desc := v.as_map()
		fmt := translations[k] or { str_field(desc, 'format') }
		entries[k] = Label{str_field(desc, 'type'), fmt, if k in translations {
			''
		} else {
			str_field(desc, 'one')
		}}
	}
	return Messages{entries}
}

fn count_text(val string) !string {
	if val.len == 0 || val.len > 15 || (val.len > 1 && val[0] == 48) { return error(invalid) }
	mut output := strings.new_builder(20)
	for i, b in val.bytes() {
		if b < 48 || b > 57 { return error(invalid) }
		if i > 0 && (val.len - i) % 3 == 0 { output.write_u8(44) }
		output.write_u8(b)
	}
	return output.str()
}

pub fn (m Messages) label(key string, value string) !string {
	entry := m.entries[key] or { return error(invalid) }
	if entry.kind == 'label' { return entry.format }
	if value.len > 1024 || !utf8.validate_str(value) || value.contains('\x00') {
		return error(invalid)
	}
	if entry.kind == 'count' {
		if value == '1' && entry.one != '' { return entry.one }
		return entry.format.replace('{value}', count_text(value)!)
	}
	return entry.format.replace('{value}', value)
}
