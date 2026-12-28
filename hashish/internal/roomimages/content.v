module roomimages

import encoding.base64
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

pub struct Fitted {
pub:
	changed bool
	content []json2.Any
	notes   []string
}

fn image_block(item json2.Any) bool {
	return item is map[string]json2.Any && str_field(item, 'type') == 'image'
}

fn base64_image(data string, mime string, limits Limits) Prepared {
	if data.len > 27962028 { return omitted(mime, false) }
	bytes := base64.decode_strict(data) or { return omitted(mime, true) }
	return prepare(bytes, mime, limits)
}

// Preserve the order and complete values of surrounding text, including
// text next to an omitted image. The host attaches notes separately.
pub fn blocks(content []json2.Any, limits Limits) !Fitted {
	if !limits.valid() { return error(invalid) }
	mut changed := false
	mut output := []json2.Any{cap: content.len}
	mut messages := []string{}
	mut count := 0
	for item in content {
		if !image_block(item) {
			output << item
			continue
		}
		count++
		obj := item.as_map()
		mime, data := str_field(obj, 'mimeType'), str_field(obj, 'data')
		result := if count > 4 { omitted(mime, false) } else { base64_image(data, mime, limits) }
		if result.data != '' && data == result.data && mime == result.mime {
			output << item
			continue
		}
		changed = true
		messages << result.notes
		if result.data != '' {
			output << json2.Any({
				'type':     json2.Any('image')
				'mimeType': result.mime
				'data':     result.data
			})
		}
	}
	return Fitted{changed, output, messages}
}

// An outer tool returns to the model. Nested calls belong to the invoking
// program, which may require original bytes for its own calculations.
pub fn after_tool(result json2.Any, nested bool, limits Limits) !json2.Any {
	if result !is map[string]json2.Any { return error(invalid) }
	blocks_in := field(result, 'output')
	if blocks_in !is []json2.Any { return result }
	count := blocks_in.count(image_block(it))
	if !contracts.image_tool(nested, count) { return result }
	fitted := blocks(blocks_in, limits)!
	if !fitted.changed { return result }
	mut out := result.clone()
	out['output'] = fitted.content
	if fitted.notes.len > 0 {
		original := field(result, 'diagnostics')
		if 'diagnostics' in result && original !is []json2.Any { return error(invalid) }
		mut diagnostics := if original is []json2.Any {
			original.clone()
		} else {
			[]json2.Any{}
		}
		diagnostics << json2.Any({
			'severity': json2.Any('info')
			'code':     'image'
			'message':  fitted.notes.join(' ')
		})
		out['diagnostics'] = diagnostics
	}
	return out
}
