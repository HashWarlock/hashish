module roomplugins

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

pub struct DebugRoute {
pub:
	section string
	conversation string
}

pub fn debug_route(parts []string) !DebugRoute {
	section := parts[0] or { 'overview' }
	conversation := parts[1] or { '' }
	known := section in ['overview','trace','prompt','context','tasks','data']
	if !contracts.debug_route(known,parts.len,conversation.len,conversation.bytes().all(it.is_digit()),
		!conversation.starts_with('0')) { return error('Unknown session view') }
	return DebugRoute{section,conversation}
}

pub fn (r DebugRoute) segments() ![]string {
	parts := if r.conversation != '' { [r.section,r.conversation] }
		else if r.section == 'overview' { []string{} } else { [r.section] }
	if debug_route(parts)! != r { return error('Unknown session view') }
	return parts
}

// Only for already authorized JSON. Preserve text and non-image data.
// The byte estimate deliberately follows Pi, including its treatment of padding.
pub fn debug_record(raw string) !json2.Any {
	return debug_value(bounded_record(raw)!)
}

fn debug_value(value json2.Any) json2.Any {
	match value {
		map[string]json2.Any {
			image := str_field(value,'type') == 'image' && field(value,'mimeType') is string
			mut obj := map[string]json2.Any{}
			for key,v in value {
				if image && key == 'data' && v is string {
					obj[key] = '[image: ${prompt_units(v)*3/4} bytes]'
				} else { obj[key] = debug_value(v) }
			}
			return obj
		}
		[]json2.Any {
			mut items := []json2.Any{cap:value.len}
			for v in value { items << debug_value(v) }
			return items
		}
		else { return value }
	}
}
