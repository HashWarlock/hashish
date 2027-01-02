module roomdebug

// Pi plugins/debug/conversation-detail.ts. Replay contributions from the
// resolved context, including omissions and replacements. Never rebuild
// the historical prompt from the agent's current registration.
import hashish.internal.model { encode, field, str_field, strings_any }
import hashish.internal.roomplugins
import json2

fn prompt(view map[string]json2.Any) !json2.Any {
	mut sections := map[string]string{}
	mut tools := map[string]json2.Any{}
	mut system := []json2.Any{}
	mut content := []string{}
	contributions := list(view, 'contributions')!
	for i, entry in list(view, 'entries')! {
		if i >= contributions.len { break }
		messages := contributions[i]
		if messages !is []json2.Any { return error(unavailable) }
		mut first := true
		for message in messages {
			if message !is map[string]json2.Any { return error(unavailable) }
			if str_field(message, 'role') != 'system' { continue }
			if first {
				system << field(entry.as_map(), 'id')
				first = false
			}
			c := content_of(message)!
			if c.text != '' { content << c.text }
			for key, value in obj(message, 'sections')! {
				if value is json2.Null {
					sections.delete(key)
				} else if value is string {
					sections[key] = value
				} else {
					return error(unavailable)
				}
			}
			for removed in list(message, 'toolsRemoved')! {
				tools.delete(str_field(removed.as_map(), 'name'))
			}
			for added in list(message, 'toolsAdded')! {
				tool := added.as_map()
				name := str_field(tool, 'name')
				tools[name] = {
					'name':        json2.Any(name)
					'description': field(tool, 'description')
					'parameters':  field(tool, 'parameters')
				}
			}
		}
	}
	mut ordered := []json2.Any{}
	for key, value in sections {
		ordered << json2.Any({
			'key':  json2.Any(key)
			'text': value
		})
	}
	return {
		'content':       json2.Any(content.join('\n\n'))
		'sections':      ordered
		'tools':         tools.values()
		'systemEntries': system
	}
}

fn message_size(m map[string]json2.Any) !json2.Any {
	role := str_field(m, 'role')
	c := content_of(m)!
	mut chars := units(c.text)
	mut row := {
		'role':   json2.Any(role)
		'images': json2.Any(c.images)
	}
	match role {
		'system' {
			if field(m, 'content') !is string { chars = 0 }
			for _, part in obj(m, 'sections')! {
				if part is string { chars += units(part) }
			}
			for added in list(m, 'toolsAdded')! {
				tool := added.as_map()
				chars += units(str_field(tool, 'description')) + units(encode(field(tool, 'parameters')))
			}
		}
		'user' {}
		'assistant' {
			chars += c.thinking + c.args
			if c.calls.len > 0 { row['tool'] = field(c.calls[0].as_map(), 'name') }
		}
		'toolResult' { row['tool'] = field(m, 'toolName') }
		else { return error(unavailable) }
	}
	row['chars'] = chars
	return row
}

fn context_detail(view map[string]json2.Any) !json2.Any {
	mut last := json2.Any(json2.null)
	mut messages := []json2.Any{}
	for message in list(view, 'messages')! {
		m := message.as_map()
		messages << message_size(m)!
		if str_field(m, 'role') == 'assistant' {
			u := obj(m, 'usage')!
			last = {
				'at':         field(m, 'timestamp')
				'model':      field(m, 'model')
				'input':      field(u, 'input')
				'cacheRead':  field(u, 'cacheRead')
				'cacheWrite': field(u, 'cacheWrite')
				'output':     field(u, 'output')
			}
		}
	}
	return {
		'head':        field(field(view, 'head').as_map(), 'id')
		'messages':    messages
		'entries':     names(list(view, 'entries')!, 'id')
		'lastRequest': last
	}
}

fn extension(value json2.Any) !json2.Any {
	// Local V agents may supply a resolved name with no declarations.
	ext := if value is string {
		{
			'name': json2.Any(value)
		}
	} else {
		value.as_map()
	}
	mut hooks := []json2.Any{}
	mut tasks := []json2.Any{}
	for item in list(ext, 'hooks')! {
		hook := item.as_map()
		hooks << json2.Any({
			'task':     field(hook, 'task')
			'handlers': strings_any(obj(hook, 'handlers')!.keys())
		})
	}
	for item in list(ext, 'tasks')! { tasks << field(obj(item.as_map(), 'definition')!, 'name') }
	return {
		'name':      field(ext, 'name')
		'namespace': field(field(ext, 'namespace').as_map(), 'name')
		'tools':     names(list(ext, 'tools')!, 'name')
		'sections':  names(list(ext, 'sections')!, 'key')
		'hooks':     hooks
		'tasks':     tasks
	}
}

fn agent_detail(agent map[string]json2.Any) !json2.Any {
	mut data := map[string]json2.Any{}
	for key in ['thinkingLevel', 'cwd', 'maxTurns', 'instructions', 'compaction'] {
		data[key] = field(agent, key)
	}
	choice := field(agent, 'model')
	data['model'] = json2.null
	if choice is map[string]json2.Any {
		data['model'] = {
			'provider': field(choice, 'provider')
			'modelId':  field(choice, 'modelId')
		}
	}
	mut extensions := []json2.Any{}
	for ext in list(agent, 'extensions')! { extensions << extension(ext)! }
	data['extensions'] = extensions
	data['tools'] = names(list(agent, 'tools')!, 'name')
	data['callable'] = names(list(agent, 'callable')!, 'name')
	data['sections'] = names(list(agent, 'sections')!, 'key')
	return data
}

fn detail(data map[string]json2.Any) !json2.Any {
	view := obj(data, 'view')!
	docs := obj(data, 'docs')!
	mut selected := map[string]json2.Any{}
	for key in ['pi.agent', 'pi.provider', 'pi.live', 'pi.inbox', 'pi.usage'] {
		selected[key] = field(docs, key)
	}
	return roomplugins.debug_record(encode({
		'record':  field(data, 'record')
		'agent':   agent_detail(obj(data, 'agent')!)!
		'prompt':  prompt(view)!
		'context': context_detail(view)!
		'docs':    selected
	}))!
}

fn english_list(source []json2.Any) string {
	labels := source.map(it.str())
	if labels.len < 3 { return labels.join(' and ') }
	return labels[..labels.len - 1].join(', ') + ', and ' + labels.last()
}

// Text for the pinned English trace marker. Use the structured fields
// from the step for a language-specific presentation.
pub fn prompt_change(step json2.Any) !string {
	message := step.as_map()
	if str_field(message, 'role') != 'system' { return error(unavailable) }
	mut parts := []string{}
	for key, action in {
		'sections': 'set'
		'removed':  'removed'
	} {
		items := list(message, key)!
		if items.len > 0 { parts << action + ' ' + english_list(items) }
	}
	for key, action in {
		'toolsAdded':   'added'
		'toolsRemoved': 'removed'
	} {
		n := list(message, key)!.len
		if n > 0 { parts << n.str() + if n == 1 { ' tool ' } else { ' tools ' } + action }
	}
	return if parts.len == 0 { 'Prompt changed' } else { 'Prompt changed: ' + parts.join('; ') }
}
