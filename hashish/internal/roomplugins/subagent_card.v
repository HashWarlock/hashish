module roomplugins

// Pi subagents/card-words.ts (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.model
import json2

pub struct SubagentCard {
pub:
	verb    string
	running string
	name    ?string
}

pub fn (_ SubagentCard) str() string {
	return '[private subagent activity]'
}

// Only complete, unescaped fields in the bounded fragment are labels.
// Do not attempt to repair truncated JSON or display the raw arguments.
fn sub_cut_field(text string, field string) ?string {
	tag := '"' + field + '":"'
	mut offset := 0
	for offset < text.len {
		start := text.index_after(tag, offset) or { return none }
		offset = start + tag.len
		for i := offset; i < text.len; i++ {
			if text[i] == `\\` { break }
			if text[i] == `"` { return text[offset..i] }
		}
	}
	return none
}

// Input comes from a transcript the host has already authorized for this
// reader. The result is a localization key and optional plain text.
pub fn subagent_card(tool string, args json2.Any) SubagentCard {
	if sub_group(tool) !in [1, 2] { return SubagentCard{verb: 'called', running: 'called'} }
	action := tool[sub_prefix.len..]
	if action == 'list' { return SubagentCard{verb: 'listed', running: 'listed'} }
	mut name := ?string(none)
	mut archive := false
	if args is map[string]json2.Any {
		for key in ['name', 'to'] {
			value := model.field(args, key)
			if value is string {
				name = value
				break
			}
		}
		archive = model.field(args, 'archive') == json2.Any(true)
	} else if args is string && args.len <= 65536 {
		name = sub_cut_field(args, 'name')
		if name == none { name = sub_cut_field(args, 'to') }
		archive = args.contains('"archive":true')
	}
	if label := name {
		if label.len > 200 || label.bytes().any(it < 32 || it == 127) { name = none }
	}
	stem := match action {
		'spawn' { 'spawned' }
		'send' { 'messaged' }
		'answer' { 'readAnswer' }
		'update' { 'updated' }
		else { if archive { 'archived' } else { 'stopped' } }
	}
	suffix := if name == none { 'Unnamed' } else if action == 'stop' { 'Agent' } else { '' }
	verb := stem + suffix
	return SubagentCard{verb, if action == 'spawn' { 'spawning' + suffix } else { verb }, name}
}
