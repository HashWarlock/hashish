module roomplugins

// Settings and Share are server-rendered fragments. The embedding host
// owns the outer POST form, authentication, CSRF protection and reload.
import encoding.html
import json2

pub struct MailCard {
pub:
	kind        string
	verb        string
	description string
}

pub fn (_ MailCard) str() string {
	return '[private agent activity]'
}

// Only a transcript reader already allowed to see the originating
// message may request its first line. Render the result as plain text.
pub fn mail_card(tool string, running bool, args json2.Any, preview bool) !MailCard {
	mut description := ''
	if tool == mail_send_tool && preview && args is map[string]json2.Any {
		text := args['message'] or { json2.Any('') }
		if text is string { description = text.all_before('\n').trim_space() }
	}
	return match tool {
		mail_send_tool {
			MailCard{'agent', if running { 'Messaging another session' } else { 'Messaged another session' }, description}
		}
		mail_prefix + 'answer' {
			MailCard{'read', if running { "Reading another session's answers" } else { "Read another session's answers" }, ''}
		}
		mail_prefix + 'stop' {
			MailCard{'agent', if running { 'Stopping another session' } else { 'Stopped another session' }, ''}
		}
		mail_prefix + 'list' {
			MailCard{'search', if running { 'Listing the sessions to message' } else { 'Listed the sessions to message' }, ''}
		}
		mail_prefix + 'inbox' {
			if args is map[string]json2.Any && 'inbox' in args {
				MailCard{'tool', if running { "Setting a session's inbox" } else { "Set a session's inbox" }, ''}
			} else {
				MailCard{'tool', if running { "Reading a session's inbox" } else { "Read a session's inbox" }, ''}
			}
		}
		else { return error(mail_denied) }
	}
}

const mail_unavailable = '<p data-things-not-available role="status">Not available</p>'

pub fn mail_share(available bool, session bool, thing bool, place string) string {
	if thing { return '' }
	if !available { return mail_unavailable }
	if place == '' { return '' }
	via := if session { ' through its agent.' } else { ' through the agents of the sessions here.' }
	return '<p data-a2a-network>People here can message, read the answers of and stop the other sessions in the agent network of ' +
		html.escape(place) + via + '</p>'
}

fn mail_option(mode string) string {
	return if mode == 'open' { 'From any session of its agent network' } else { 'Only replies to its own messages' }
}

// The signed-in session's settings grant is independent of switch authority.
// A host may render several fragments on one page, each with its own DOM id.
pub fn mail_panel(key string, switches ToolSettings, editable bool, session bool, settings ?MailSettings) !string {
	if !mail_id(key) { return error(mail_denied) }
	if !switches.present { return mail_unavailable }
	mut parts := ['<section data-mail-panel aria-label="Agent messaging">']
	for name, label in {
		'send': 'Message other sessions'
		'answer': "Read other sessions' answers"
		'stop': "Stop other sessions' work"
		'list': 'List the sessions it may message'
		'manage': 'Manage agent tools'
	} {
		on := name !in switches.disabled
		state := if on { 'On' } else { 'Off' }
		value := if on { 'off' } else { 'on' }
		disabled := if editable { '' } else { ' disabled' }
		parts << '<button type="submit" role="switch" aria-checked="${on}" data-switch="${name}" name="${name}" value="${value}"${disabled}>' +
			'<span>' + html.escape(label) + '</span><span aria-hidden="true">' + state + '</span></button>'
	}
	if session {
		current := settings or { return parts.join('') + mail_unavailable + '</section>' }
		value := current.value
		if value.inbox !in ['open', 'replies'] { return error(mail_denied) }
		id := 'inbox-' + key
		parts << '<div data-a2a-inbox="${value.inbox}">'
		title := '<strong>Messages from other sessions</strong><span>' + mail_option(value.inbox) + '</span>'
		if current.editable {
			parts << '<button type="button" data-a2a-inbox-pick popovertarget="${id}">' + title + '</button>'
		} else {
			parts << title
		}
		if !value.explicit {
			parts << if value.hidden { '<small>Its default while Private: only replies</small>' } else { '<small>Its default</small>' }
		}
		if current.editable {
			parts << '<div role="menu" aria-label="Inbox access" popover id="${id}" data-open data-pick-sheet>'
			for mode in ['open', 'replies'] {
				parts << '<button type="submit" role="menuitemradio" aria-checked="${mode == value.inbox}" name="inbox" value="${mode}" data-pick-option="${mode}">' +
					mail_option(mode) + '</button>'
			}
			parts << '</div>'
		}
		parts << '</div>'
	}
	return parts.join('') + '</section>'
}
