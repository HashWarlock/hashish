module roomplugins

import encoding.html
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import json2

// A reference belongs to a particular visit. Only the trusted transcript
// adapter supplies the name and optional result key. The browser receives
// an index into the host's references, never a lookup by arbitrary name.
@[noinit]
pub struct SubagentReference {
	visit  &AgentVisit
	name   string
	key    string
}

pub fn (_ SubagentReference) str() string { return '[private conversation link]' }

pub struct SubagentMessages {
pub:
	instructions string
	answer       string
}

pub fn (_ SubagentMessages) str() string { return '[private conversation messages]' }

pub struct SubagentPane {
pub:
	target SubagentTarget
	path   string
	markup string
}

pub fn (_ SubagentPane) str() string { return '[private conversation pane]' }

fn (link SubagentReference) resolve() !SubagentTarget {
	v := link.visit
	v.base.gate.lock()
	defer { v.base.gate.unlock() }
	book := v.book(false)!
	mut key := link.key
	if key == '' {
		for id, row in book.settings {
			if source_text(row, 'name') == link.name && id !in book.archived {
				if key != '' { return error(owner_invalid) }
				key = id
			}
		}
	}
	if key in ['', '.', '..'] { return error(owner_invalid) }
	target := book.list_target(v.scope.session, key)!
	if !contracts.sub_reference(link.key != '', target.conversation == link.key,
		target.name == link.name, target.archived) { return error(owner_invalid) }
	v.access(false)!
	return target
}

// Links in a sender line or a settled tool result keep the original ID.
pub fn (p SubagentList) sender(key string, name string) !SubagentReference {
	if !profile_label(key) || !profile_string(name, false) { return error(owner_invalid) }
	link := SubagentReference{p.visit, name, key}
	link.resolve()!
	return link
}

// A missing details field is specific to a settled script. An invalid
// explicit result must never fall back to a different conversation.
pub fn (p SubagentList) spawn_link(tool string, args string, details ?string) !SubagentReference {
	if tool != sub_prefix + 'spawn' || args.len > 65536 { return error(owner_invalid) }
	input := model.parse_json(args) or { return error(owner_invalid) }
	if input !is map[string]json2.Any || !model.unique_json_keys(args, input) {
		return error(owner_invalid)
	}
	name := model.str_field(input.as_map(), 'name')
	if !profile_string(name, false) { return error(owner_invalid) }
	if raw := details {
		if raw.len > 65536 { return error(owner_invalid) }
		value := model.parse_json(raw) or { return error(owner_invalid) }
		if value !is map[string]json2.Any || !model.unique_json_keys(raw, value) {
			return error(owner_invalid)
		}
		return p.sender(model.str_field(value.as_map(), 'conversation'), name)!
	}
	link := SubagentReference{p.visit, name, ''}
	link.resolve()!
	return link
}

// For a list or command selection preserve the row gate. A caller cannot
// substitute a raw key for a menu entry the visit did not actually show.
pub fn (p SubagentList) row_link(key string) !SubagentReference {
	row := p.open(key)!
	return SubagentReference{p.visit, row.name, row.conversation}
}

fn valid_pane_text(text string) bool {
	return text.len <= 262144 && utf8.validate_str(text) && !text.contains('\x00')
}

pub fn (link SubagentReference) report(body string, area bool, index int) !string {
	if link.key == '' || !valid_pane_text(body) || index < 0 { return error(owner_invalid) }
	t := link.resolve()!
	name := html.escape(t.name)
	label := if area {
		'<button type="button" data-transcript-sender data-transcript-sender-open="${t.conversation}" data-agent-link="${index}">${name}</button>'
	} else { '<span data-transcript-sender>${name}</span>' }
	return '<article data-transcript-user>' + label + '<div data-transcript-agent-output><p data-transcript-markdown>' + html.escape(body) + '</p></div></article>'
}

pub fn (link SubagentReference) card(index int) !string {
	if index < 0 { return error(owner_invalid) }
	t := link.resolve()!
	name := html.escape(t.name)
	return '<article data-subagent-card="${name}"><button type="button" data-agent-link="${index}" data-subagent-card-open="${name}">${name}</button><span>Started</span></article>'
}

// Read only the resolved conversation. The trusted reader enforces any
// narrower message permissions. Never hold the deployment lock across it.
pub fn (link SubagentReference) pane(read fn (SubagentScope, string) !SubagentMessages) !SubagentPane {
	t := link.resolve()!
	messages := read(link.visit.scope, t.conversation) or { return error(owner_forbidden) }
	valid := valid_pane_text(messages.instructions) && valid_pane_text(messages.answer)
	current := link.resolve()!
	if !contracts.sub_pane_reply(current.conversation == t.conversation, current.name == t.name,
		current.archived == t.archived, valid) { return error(owner_forbidden) }
	key := t.conversation
	name := html.escape(t.name)
	status := if t.archived { '<p data-composer-state role="status">Sending restores this subagent</p>' } else { '' }
	return SubagentPane{
		target: t
		path: '/-/~side/pi.subagents.pane/' + key
		markup: '<section tabindex="-1" aria-label="${name}" data-subagents-pane="${key}">'
			+ '<header data-pane-tab>${name}</header><div data-transcript="${key}">'
			+ '<p data-transcript-user>' + html.escape(messages.instructions) + '</p>'
			+ '<p data-transcript-answer>' + html.escape(messages.answer) + '</p></div>'
			+ '<div data-composer>' + status + '<textarea aria-label="Message ${name}" placeholder="Message ${name}…"></textarea></div></section>'
	}
}
