module roomtranscript

// Pi rows/live-rows.tsx (MIT, docs/vroom/PI-LICENSE). One instance per
// authorized conversation. Inputs are already reader-visible words and
// opaque mention handles. Never pass raw model messages to this projection.
import encoding.html
import hashish.internal.contracts
import strings

pub struct DraftPiece {
pub:
	text    string
	mention string
}

pub struct QueuedInput {
pub:
	id     i64
	mode   string
	kind   string
	author InputAuthor
	parts  []DraftPiece
	drawn  bool
	body   string
}

struct QueueLine {
	item     QueuedInput
	sender   Sender
	can_open bool
	note     bool
	action   int
	busy     bool
}

pub struct RowPatch {
pub:
	id     i64
	markup string
}

pub struct QueueChange {
pub:
	order  []i64
	remove []i64
	render []RowPatch
}

struct Taking {
	ticket i64
	item   QueuedInput
}

// A ticket belongs to one request, even when a feed update removes the
// row before the successful reply reaches the composer.
pub struct QueuedRows {
mut:
	reader string
	grant  bool
	labels TranscriptLabels
	order  []i64
	lines  map[i64]QueueLine
	taking map[i64]Taking
	serial i64
}

fn (q QueueLine) markup(view Readership, labels TranscriptLabels) string {
	mut out := strings.new_builder(192)
	out.write_string('<article data-transcript-user data-queued="' + q.item.id.str() + '">')
	out.write_string(view.sender_line(q.sender, labels))
	if q.item.drawn {
		out.write_string('<div data-drawn>' + html.escape(q.item.body) + '</div>')
	} else {
		for part in q.item.parts {
			if part.mention == '' {
				out.write_string(html.escape(part.text))
			} else {
				out.write_string('<span data-mention>' + html.escape(part.text) + '</span>')
			}
		}
	}
	if q.note {
		note := if q.item.mode == 'steer' { labels.steer } else { labels.follow_up }
		out.write_string('<small data-queued-note>' + html.escape(note) + '</small>')
	}
	if q.action > 0 {
		block := if q.busy { ' disabled' } else { '' }
		if q.action == 2 {
			out.write_string('<button type="button" data-queued-edit' + block + '>' + html.escape(labels.edit) + '</button>')
		}
		out.write_string('<button type="button" data-queued-cancel' + block + '>' + html.escape(labels.cancel) + '</button>')
	}
	out.write_string('</article>')
	return out.str()
}

// Compare only visible neighbours. Compute all changes before replacing
// the snapshot so malformed batches cannot partially replace a transcript.
pub fn (mut rows QueuedRows) update(view Readership, inputs []QueuedInput, labels TranscriptLabels) !QueueChange {
	if inputs.len > 4096 { return error('Too many queued inputs') }
	mut seen := map[i64]bool{}
	mut visible := []QueuedInput{cap: inputs.len}
	for item in inputs {
		if item.id < 0 || item.id in seen { return error('Invalid queue identity') }
		seen[item.id] = true
		if show_queued_input(item.mode, item.kind) {
			visible << QueuedInput{ ...item, parts: if item.drawn {
				[]DraftPiece{}
			} else {
				item.parts.clone()
			}, body: if item.drawn { item.body } else { '' } }
		}
	}
	if view.reader != rows.reader || !view.withdraw { rows.taking.clear() }
	mut lines := map[i64]QueueLine{}
	mut order := []i64{cap: visible.len}
	mut patches := []RowPatch{}
	for i, item in visible {
		order << item.id
		has_next := i + 1 < visible.len
		skip_note := contracts.transcript_share_note(true, has_next, has_next && item.mode == visible[i + 1].mode,
			has_next && item.author.same_author(visible[i + 1].author))
		sender := view.sender(item.author, item.kind != '' && item.kind != 'pi.user')
		action := contracts.transcript_take_back(item.author.kind == 'person', view.reader != '',
			item.author.person == view.reader, view.withdraw, item.drawn)
		line := QueueLine{item, sender, sender.kind == 'subagent' && sender.conversation in view.open_conversations, !skip_note, action, item.id in rows.taking}
		lines[item.id] = line
		if rows.labels != labels || item.id !in rows.lines || line != rows.lines[item.id] {
			patches << RowPatch{item.id, line.markup(view, labels)}
		}
	}
	removed := rows.order.filter(it !in lines)
	rows.reader = view.reader
	rows.grant = view.withdraw
	rows.labels = labels
	rows.order = order.clone()
	rows.lines = lines.move()
	return QueueChange{order, removed, patches}
}

// The host must recheck the signed sender and withdrawal grant atomically
// with the feed operation. Repeated clicks issue no second request.
pub fn (mut rows QueuedRows) take_back(id i64, edit bool) !i64 {
	line := rows.lines[id] or { return error('Message unavailable') }
	if !rows.grant || line.action == 0 || (edit && line.action != 2) {
		return error('Message unavailable')
	}
	if id in rows.taking { return 0 }
	if rows.taking.len >= 4096 || rows.serial == max_i64 {
		return error('Withdrawal limit exceeded')
	}
	rows.serial++
	rows.taking[id] = Taking{rows.serial, line.item}
	return rows.serial
}

pub struct TakeBack {
pub:
	focus   bool
	failure string
	draft   []DraftPiece
}

// Apply this result to the current draft only when focus is true. A
// cancellation returns words too, but never materializes a drawn body.
pub fn (mut rows QueuedRows) resolve(id i64, ticket i64, result string, failure string, draft []DraftPiece) !TakeBack {
	pending := rows.taking[id] or { return TakeBack{} }
	if result !in ['busy', 'gone', 'failed', 'withdrawn'] {
		return error('Invalid withdrawal result')
	}
	decision := contracts.transcript_withdrawal(ticket == pending.ticket && rows.grant, result == 'busy',
		result == 'withdrawn', !pending.item.drawn)
	if decision == 0 { return TakeBack{} }
	rows.taking.delete(id)
	if decision < 0 {
		return TakeBack{ failure: if result == 'gone' { rows.labels.gone } else { failure } }
	}
	if decision == 1 { return TakeBack{} }
	mut restored := pending.item.parts.clone()
	if restored.len > 0 && draft.len > 0 { restored << DraftPiece{ text: '\n' } }
	restored << draft
	return TakeBack{ focus: true, draft: restored }
}
