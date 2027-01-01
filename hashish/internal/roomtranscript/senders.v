module roomtranscript

// Pi senders.ts and message-sender.tsx (MIT, docs/vroom/PI-LICENSE).
// Names are for display. Only the trusted host supplies the entry metadata,
// the signed-in reader and the directory that reader may currently see.
import encoding.html
import hashish.internal.contracts

pub struct InputAuthor {
pub:
	kind         string
	person       string
	name         string
	session      string
	conversation string
	outcome      string
	plugin       string
}

pub struct Sender {
pub:
	kind         string
	name         string
	title        string
	conversation string
	outcome      string
}

pub struct Readership {
pub:
	reader             string
	names              map[string]string
	withdraw           bool
	open_conversations []string
}

pub fn (a InputAuthor) same_author(b InputAuthor) bool {
	if a.kind != b.kind { return false }
	return match a.kind {
		'' { a == InputAuthor{} && b == InputAuthor{} }
		'person' { a.person != '' && a.person == b.person }
		'agent' { a.session != '' && a.session == b.session }
		'subagent', 'conversation' { a.conversation != '' && a.conversation == b.conversation }
		'plugin' { a.plugin != '' && a.plugin == b.plugin && a.name == b.name }
		else { false }
	}
}

// An empty author on an entry from another plugin is anonymous. Only a
// plain Durable input with no plugin entry defaults to this session's agent.
pub fn (view Readership) sender(a InputAuthor, foreign_entry bool) Sender {
	if contracts.transcript_reader(a.kind == 'person' && a.person != '', view.reader != '',
		a.person == view.reader) {
		return Sender{ kind: 'reader' }
	}
	match a.kind {
		'' {
			if !foreign_entry && a == InputAuthor{} { return Sender{ kind: 'agent' } }
		}
		'person' {
			if a.person != '' {
				name := view.names[a.person]
				return Sender{ kind: 'person', name: if name != '' { name } else { a.name } }
			}
		}
		'agent' { return Sender{ kind: 'agent', title: a.name } }
		'subagent', 'conversation' {
			return Sender{
				kind:         'subagent'
				name:         a.name
				conversation: a.conversation
				outcome:      if a.kind == 'subagent' { a.outcome } else { '' }
			}
		}
		'plugin' { return Sender{ kind: 'plugin', name: a.name } }
		else {}
	}
	return Sender{ kind: 'person' }
}

pub struct TranscriptLabels {
pub:
	someone   string = 'Someone'
	agent     string = 'Agent'
	failed    string = '{name} · failed'
	stopped   string = '{name} · stopped'
	open      string = 'Open {name}'
	steer     string = 'Queued (steer)'
	follow_up string = 'Queued (follow-up)'
	edit      string = 'Edit'
	cancel    string = 'Cancel'
	gone      string = 'That message was no longer queued.'
}

fn agent_icon(label string) string {
	attr := if label == '' {
		'aria-hidden="true"'
	} else {
		'role="img" aria-label="' + html.escape(label) + '"'
	}
	return '<svg width="1em" height="1em" viewBox="0 0 16 16" fill="none" stroke="currentColor" ' +
		attr + '><rect x="2" y="4" width="12" height="10" rx="2"/><path d="M8 4V1M6 8v2m4-2v2"/></svg>'
}

pub fn (view Readership) sender_line(sender Sender, labels TranscriptLabels) string {
	mut body := ''
	match sender.kind {
		'person' {
			body = html.escape(if sender.name == '' { labels.someone } else { sender.name })
		}
		'agent' {
			body = if sender.title == '' {
				agent_icon('') + html.escape(labels.agent)
			} else {
				agent_icon(labels.agent) + html.escape(sender.title)
			}
		}
		'plugin' {
			body = '<svg width="1em" height="1em" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M8 1l4 6H4zM1 9h6v6H1z"/><circle cx="12" cy="12" r="3"/></svg>' + html.escape(sender.name)
		}
		'subagent' {
			words := match sender.outcome {
				'failed' { labels.failed.replace('{name}', sender.name) }
				'stopped' { labels.stopped.replace('{name}', sender.name) }
				else { sender.name }
			}
			body = agent_icon(labels.agent) + html.escape(words)
			if sender.conversation != '' && sender.conversation in view.open_conversations {
				body = '<button type="button" data-transcript-sender-open="' + html.escape(sender.conversation) +
					'" aria-label="' + html.escape(labels.open.replace('{name}', words)) + '">' + body + '</button>'
			}
		}
		else { return '' }
	}
	return '<span data-transcript-sender="' + sender.kind + '">' + body + '</span>'
}
