module roomplugins

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, str_field, unique_json_keys }
import json2

const frame_rejected = 'Invalid widget message'

// The host supplies these from the active frame and its pending calls,
// independently of the untrusted message payload.
pub struct WidgetBinding {
pub:
	frame string
	approved bool
	pending string
}

fn bounded_record(raw string) !json2.Any {
	if raw.len > 8388608 || !utf8.validate_str(raw) { return error('Invalid record') }
	mut depth := 0
	mut quoted := false
	mut escape := false
	for c in raw {
		if escape { escape = false; continue }
		if c == `"` { quoted = !quoted; continue }
		if quoted { escape = c == `\\`; continue }
		if c in [`{`,`[`] { depth++ }
		if c in [`}`,`]`] { depth-- }
		if depth > 64 || depth < 0 { return error('Invalid record') }
	}
	value := parse_json(raw) or { return error('Invalid record') }
	if !unique_json_keys(raw,value) { return error('Invalid record') }
	return value
}

fn frame_report(text string) string {
	if text.len <= 2000 { return text }
	mut units := 0
	for i,r in text.runes() {
		units += prompt_width(r)
		if units > 2000 { return text.runes()[..i].string() }
	}
	return text
}

fn frame_answer(id string, row map[string]json2.Any) !json2.Any {
	ok := field(row,'ok')
	if ok !is bool { return error(frame_rejected) }
	mut result := {'id':json2.Any(id),'ok':ok}
	if !ok {
		result['error'] = frame_report(str_field(row,'error'))
	} else if 'json' in row {
		data := field(row,'json')
		if data !is string { return error(frame_rejected) }
		n := prompt_units(data)
		if contracts.widget_payload('answer',n) == 2 {
			result['ok'] = false
			result['error'] = 'The value is ${n} characters of JSON; at most 1048576'
		} else { result['json'] = data }
	}
	return result
}

// Validate and project the envelope only. The receiving store must
// separately validate any JSON text or state operations before use.
pub fn widget_message(binding WidgetBinding, source string, raw string) !json2.Any {
	if !binding.approved || binding.frame == '' || binding.frame != source { return error(frame_rejected) }
	value := bounded_record(raw) or { return error(frame_rejected) }
	if value !is map[string]json2.Any { return error(frame_rejected) }
	row := value.as_map()
	kind := str_field(row,'kind')
	id := str_field(row,'id')
	if !contracts.widget_admission(binding.approved,binding.frame == source,
		str_field(row,'channel') == 'pi.html-widgets',kind,id == binding.pending) { return error(frame_rejected) }
	mut out := {'kind':json2.Any(kind)}
	if kind in ['answer','send','change'] {
		if id == '' || prompt_units(id) > 64 { return error(frame_rejected) }
		if kind != 'answer' { out['id'] = id }
	}
	match kind {
		'error' {
			text := str_field(row,'text')
			if text == '' { return error(frame_rejected) }
			origin := str_field(row,'source')
			category := if origin in ['console','blocked'] { origin } else { 'uncaught' }
			out['report'] = {'kind':json2.Any(category),'text':frame_report(text)}
		}
		'ready' {}
		'answer' { out['answer'] = frame_answer(id,row)! }
		'change' {
			ops := field(row,'ops')
			if ops !is []json2.Any || contracts.widget_payload(kind,ops.as_array().len) != 1 {
				return error(frame_rejected)
			}
			out['ops'] = ops
		}
		'presence-set','send' {
			data := str_field(row,'json')
			if contracts.widget_payload(kind,prompt_units(data)) != 1 { return error(frame_rejected) }
			out['json'] = data
		}
		else { return error(frame_rejected) }
	}
	return out
}
