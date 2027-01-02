// Offline fixture for pinned Pi callbacks. Test-only transport, one
// authorized device and one open transcript, no sockets or credentials.
module main

import hashish.internal.roomroles
import hashish.internal.roomtranscript as transcript
import json2
import os

struct Answer {
	id     i64
	result transcript.ChatAnswer
}

struct Event {
	op        string
	sender    transcript.Sender
	reader    string
	items     []transcript.QueuedInput
	slot      transcript.ChatSlot
	count     int
	first     []string
	toggle    bool
	parties   []transcript.ChatParty
	answers   []Answer
	requested string
	grants    []roomroles.Grant
	members   map[string][]string
}

struct Frame {
	markup   string
	queue    transcript.QueueChange
	slot     transcript.ChatSlot
	plan     transcript.ChatPlan
	composer transcript.ChatComposer
	sent     string
	failure  string
}

struct Page {
mut:
	rows   transcript.QueuedRows
	slot   transcript.ChatSlot
	checks transcript.ChatChecks
	access string
}

const session = 'deploy'
const agent = 'agent'
const person = 'anna'

// Apply the project's role resolver to each person currently named by a
// share row or membership. None of these identities travel back in a frame.
fn (mut page Page) roles(event Event) !Frame {
	mut people := map[string]bool{}
	mut groups := map[string][]string{}
	for party in event.parties {
		if party.kind == 'person' { people[party.id] = true }
	}
	for group, members in event.members {
		for member in members {
			people[member] = true
			groups[member] << group
		}
	}
	path := [roomroles.Step{ at: session }, roomroles.Step{ at: 'product' }, roomroles.Step{ at: 'pi' }]
	mut sends := map[string]bool{}
	for id, _ in people {
		role := roomroles.decide_item(id, groups[id], path, event.grants, agent, session)!
		sends[id] = role.role in ['participant', 'editor', 'admin'] || 'send' in role.extras
	}
	scope := transcript.ChatScope{session, agent, person, true, event.parties, event.members, sends}
	page.slot = page.slot.decide(session, person, 1, [person], event.toggle)
	for _ in 0 .. 16 {
		mut answers := map[i64]transcript.ChatAnswer{}
		for h in page.checks.held() {
			answers[h.id] = scope.answer(h.question)!
		}
		plan := page.checks.plan(session, agent, person, event.parties, answers)!
		if plan.access != 'loading' {
			page.access = plan.access
			return Frame{ slot: page.slot, composer: page.slot.composer(page.access, true) }
		}
	}
	return error('Chat access did not settle')
}

fn (mut page Page) apply(event Event) !Frame {
	match event.op {
		'reset' {
			page = Page{ slot: event.slot, access: 'loading' }
			return Frame{}
		}
		'sender' {
			view := transcript.Readership{ open_conversations: [event.sender.conversation] }
			return Frame{ markup: view.sender_line(event.sender, transcript.TranscriptLabels{}) }
		}
		'queue' {
			view := transcript.Readership{ reader: event.reader }
			return Frame{ queue: page.rows.update(view, event.items, transcript.TranscriptLabels{})! }
		}
		'presence' {
			page.slot = page.slot.decide(session, event.reader, event.count, event.first, event.toggle)
			return Frame{ slot: page.slot, composer: page.slot.composer('shared', true) }
		}
		'chat' {
			page.slot = page.slot.decide(session, person, 1, [person], event.toggle)
			mut answers := map[i64]transcript.ChatAnswer{}
			for answer in event.answers { answers[answer.id] = answer.result }
			plan := page.checks.plan(session, agent, person, event.parties, answers)!
			page.access = plan.access
			return Frame{ plan: plan, slot: page.slot, composer: page.slot.composer(plan.access, true) }
		}
		'submit' {
			to := page.slot.submit(page.access, true, event.requested) or { return Frame{ failure: err.msg() } }
			return Frame{ sent: to }
		}
		'roles' { return page.roles(event) }
		else { return error('Unexpected transcript event') }
	}
}

fn main() {
	mut page := Page{}
	for {
		line := os.get_raw_line()
		if line == '' { break }
		if line.len > 1048576 { exit(2) }
		event := json2.decode[Event](line, strict: true)!
		frame := page.apply(event)!
		println(json2.encode(frame))
		flush_stdout()
	}
}
