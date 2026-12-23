module durable

// Pi Durable prompt.ts and Pi AI utils/transcript.ts. See docs/vroom/PI-LICENSE.
// Inputs must be bounded, authorized messages and trusted section results.
// A proposed declaration never grants access or starts an executor.
import hashish.internal.model { encode, field, str_field }
import json2
import sdk.extension.prompt

pub struct PromptState {
pub:
	sections map[string]string
	tools    map[string]json2.Any
}

fn prompt_name(raw json2.Any) !string {
	if raw !is map[string]json2.Any { return error('Expected tool declaration') }
	name := str_field(raw, 'name')
	if name == '' { return error('Expected tool name') }
	return name
}

// Project the same public declaration fields in a stable order. Inner schema
// property order is significant to the pinned Pi AI declaration comparison.
fn prompt_tool(raw json2.Any) !json2.Any {
	name := prompt_name(raw)!
	item := raw.as_map()
	description := field(item, 'description')
	parameters := field(item, 'parameters')
	if description !is string || parameters !is map[string]json2.Any {
		return error('Invalid prompt tool fields')
	}
	mut tool := {
		'name':        json2.Any(name)
		'description': json2.Any(description)
		'parameters':  tail_snapshot(parameters)
	}
	if 'constrainedSampling' in item {
		mode := field(item, 'constrainedSampling')
		if mode !is map[string]json2.Any && mode != json2.Any(false) {
			return error('Invalid sampling declaration')
		}
		tool['constrainedSampling'] = tail_snapshot(mode)
	}
	return tool
}

pub fn prompt_state(messages []json2.Any) !PromptState {
	mut shown := map[string]string{}
	mut tools := map[string]json2.Any{}
	for raw in messages {
		if raw !is map[string]json2.Any { return error('Invalid prompt message') }
		if str_field(raw, 'role') != 'system' { continue }
		if 'sections' in raw {
			sections := field(raw, 'sections')
			if sections !is map[string]json2.Any { return error('Invalid prompt section patch') }
			for key, value in sections {
				if key == '' { return error('Missing section key') }
				match value {
					string { shown[key] = value }
					json2.Null { shown.delete(key) }
					else { return error('Invalid section value') }
				}
			}
		}
		for tool in range_list(raw, 'toolsRemoved')! { tools.delete(prompt_name(tool)!) }
		for tool in range_list(raw, 'toolsAdded')! {
			tools[prompt_name(tool)!] = prompt_tool(tool)!
		}
	}
	return PromptState{ sections: shown, tools: tools }
}

fn prompt_baseline(view map[string]json2.Any) !(bool, []json2.Any) {
	head := field(view, 'head')
	if head is json2.Null { return false, []json2.Any{} }
	if head !is map[string]json2.Any { return error('Invalid prompt marker') }
	marker := range_number(head, 'id')!
	mut edits := []json2.Any{}
	mut previous := i64(0)
	// A context view starts with its marker, then replays the retained
	// non-marker rows in order, including entries older than that marker.
	mut marker_first := false
	mut newer := false
	for i, item in range_list(view, 'entries')! {
		if item !is map[string]json2.Any { return error('Invalid prompt entry') }
		id := range_number(item, 'id')!
		if i == 0 && id == marker {
			marker_first = true
		} else {
			if id <= previous || (marker_first && id == marker) {
				return error('Unordered prompt entries')
			}
			previous = id
		}
		if str_field(item, 'kind') != 'pi.system' { continue }
		if id > marker {
			newer = true
			continue
		}
		edits << json2.Any({
			'target': json2.Any(id)
			'action': 'omit'
		})
	}
	if newer { return false, []json2.Any{} }
	return true, edits
}

// Accept the detached ContextRange.view projection. A missing change returns
// JSON null. On a new head even an empty baseline is a meaningful entry.
pub fn prompt_draft(view map[string]json2.Any, desired map[string]string, tools []json2.Any, timestamp i64) !json2.Any {
	if timestamp < 0 || timestamp > compaction_safe || 'messages' !in view || 'entries' !in view || '' in desired {
		return error('Invalid prompt input')
	}
	shown := prompt_state(range_list(view, 'messages')!)!
	baseline, edits := prompt_baseline(view)!
	patch := prompt.patch(shown.sections, desired, baseline)
	mut added := []json2.Any{}
	mut removed := []json2.Any{}
	mut current := map[string]json2.Any{}
	for raw in tools {
		name := prompt_name(raw)!
		if name in current { return error('Duplicate prompt tool name') }
		tool := prompt_tool(raw)!
		current[name] = tool
		if baseline || name !in shown.tools || encode(field(shown.tools, name)) != encode(tool) {
			added << tool
		}
	}
	if !baseline {
		for name, old in shown.tools {
			if name !in current || encode(old) != encode(field(current, name)) {
				removed << json2.Any({
					'name': json2.Any(name)
				})
			}
		}
	}
	if !baseline && patch.len == 0 && removed.len == 0 && added.len == 0 {
		return json2.Any(json2.null)
	}
	mut msg := {
		'role':      json2.Any('system')
		'content':   ''
		'timestamp': timestamp
	}
	if baseline || patch.len > 0 { msg['sections'] = patch }
	if removed.len > 0 { msg['toolsRemoved'] = removed }
	if added.len > 0 { msg['toolsAdded'] = added }
	mut draft := {
		'model': json2.Any([json2.Any(msg)])
	}
	if edits.len > 0 { draft['edits'] = edits }
	return draft
}
