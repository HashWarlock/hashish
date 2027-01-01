module roomtranscript

// Pi chat-mode.tsx, chat-member.ts, server.ts (MIT, docs/vroom/PI-LICENSE).
// Device preference only. The host stores the result in the signed-in
// person's page slot, never in the shared transcript or a session grant.
import hashish.internal.contracts

pub struct ChatSlot {
pub:
	key     string
	version int
	value   string
}

pub fn (slot ChatSlot) decide(session string, person string, count int, first []string, toggle bool) ChatSlot {
	if person == '' || session == '' || person.contains(':') { return ChatSlot{} }
	key := 'pi.page-slot:' + person + ':pi.transcript.chat-mode:' + person + ':' + session
	saved := if slot.key == key && slot.version == 1 {
		['', 'direct', 'chat'].index(slot.value)
	} else {
		0
	}
	mode := contracts.transcript_chat_mode(true, saved, person in first, count, toggle)
	return ChatSlot{key, 1, ['', 'direct', 'chat'][mode]}
}

pub struct ChatParty {
pub:
	kind string
	id   string
}

// ChatScope stays on the server. Build it from one coherent access revision
// for the session's own agent. sends is the effective person-level Send tick
// (including overrides), never a group's nominal role or online presence.
pub struct ChatScope {
pub:
	session string
	thing   string
	reader  string
	grant   bool
	parties []ChatParty
	members map[string][]string
	sends   map[string]bool
}

pub struct ChatQuestion {
pub:
	session string
	thing   string
	row     int
	group   string
	index   int
}

// Only this pair crosses back to the page. The caller supplies neither a
// person to inspect nor a putative membership list.
pub struct ChatAnswer {
pub:
	sends bool
	size  int
}

pub fn (scope ChatScope) answer(q ChatQuestion) !ChatAnswer {
	if scope.reader == '' { return error('Only people have chat mode') }
	admitted := contracts.transcript_chat_probe(scope.reader != '', scope.session != '' && scope.session == q.session,
		scope.thing != '' && scope.thing == q.thing, scope.grant, q.row >= 0 && q.row < scope.parties.len)
	if !admitted || q.index < 0 { return ChatAnswer{} }
	party := scope.parties[q.row]
	if party.id == '' { return ChatAnswer{} }
	mut member := ''
	mut size := 0
	if party.kind == 'person' && q.group == '' && q.index == 0 {
		member = party.id
		size = 1
	} else if party.kind == 'group' && party.id == q.group {
		people := scope.members[q.group] or { return ChatAnswer{} }
		if people.len > 4096 { return error('Too many group members') }
		size = people.len
		if q.index < people.len { member = people[q.index] }
	}
	return ChatAnswer{contracts.transcript_chat_member(admitted, member != '', scope.reader == member,
		scope.sends[member]), size}
}

pub struct ChatHold {
pub:
	id       i64
	question ChatQuestion
}

pub struct ChatPlan {
pub:
	access  string
	hold    []ChatHold
	release []i64
}

// Each page owns a separate set of holds. Supply the latest answers for
// the current access revision, keyed by live ticket. Releasing a ticket
// also retires all replies from its old row, even after a reorder.
pub struct ChatChecks {
mut:
	session string
	thing   string
	reader  string
	parties []ChatParty
	active  []ChatHold
	serial  i64
}

pub fn (checks ChatChecks) held() []ChatHold {
	return checks.active.clone()
}

pub fn (mut checks ChatChecks) plan(session string, thing string, reader string, parties []ChatParty, answers map[i64]ChatAnswer) !ChatPlan {
	if parties.len > 4096 { return error('Too many chat parties') }
	ready := session != '' && thing != '' && reader != ''
	mut previous := map[int][]ChatHold{}
	if ready && checks.reader == reader && checks.thing == thing && checks.session == session {
		for h in checks.active {
			row := h.question.row
			if row < parties.len && checks.parties[row] == parties[row] {
				previous[row] << h
			}
		}
	}
	mut wanted := map[int]string{}
	mut waiting := false
	mut found := -1
	mut witness := -1
	if ready {
		for row, party in parties {
			if party.kind == 'agent' || (party.kind == 'person' && party.id == reader) { continue }
			if party.kind !in ['group', 'person'] || party.id == '' {
				return error('Invalid chat party')
			}
			group := if party.kind == 'group' { party.id } else { '' }
			wanted[row] = group
			old := previous[row]
			if old.len == 0 || old[0].question.group != group {
				previous.delete(row)
				waiting = true
				continue
			}
			for i, h in old {
				a := answers[h.id] or {
					waiting = true
					continue
				}
				if a.size < 0 || a.size > 4096 { return error('Invalid member count') }
				if found == -1 && a.sends && i < a.size && old[0].id in answers && i < answers[old[0].id].size {
					found = row
					witness = i
				}
			}
		}
	}
	mut keep := map[i64]bool{}
	mut next := []ChatHold{}
	mut start := []ChatHold{}
	mut serial := checks.serial
	for row, group in wanted {
		old := previous[row]
		mut count := 1
		if group != '' && old.len > 0 {
			size := if old[0].id in answers { answers[old[0].id].size } else { old.len }
			count = contracts.transcript_chat_prefix(size, old.len, found >= 0, if found == row {
				witness
			} else {
				-1
			}, waiting)
		}
		if next.len + count > 4096 { return error('Too many chat member checks') }
		for i in 0 .. count {
			if i < old.len {
				next << old[i]
				keep[old[i].id] = true
			} else {
				if serial == max_i64 { return error('Chat ticket limit exceeded') }
				serial++
				h := ChatHold{serial, ChatQuestion{session, thing, row, group, i}}
				next << h
				start << h
			}
		}
	}
	release := checks.active.filter(it.id !in keep).map(it.id)
	checks.session = session
	checks.thing = thing
	checks.reader = reader
	checks.parties = parties.clone()
	checks.active = next
	checks.serial = serial
	access := if reader == '' {
		'solo'
	} else if !ready || start.len > 0 || release.len > 0 {
		'loading'
	} else if found >= 0 {
		'shared'
	} else if waiting {
		'loading'
	} else {
		'solo'
	}
	return ChatPlan{access, start, release}
}

// Compute the button and the send guard from the same snapshot. A saved
// chat is not permission to send. Unresolved access never redirects it.
pub struct ChatComposer {
pub:
	toggle      string
	pending     bool
	destination string
}

pub fn (slot ChatSlot) composer(access string, grant bool) ChatComposer {
	resolved := access in ['shared', 'solo']
	chat := slot.value == 'chat' && slot.version == 1
	on := grant && access == 'shared' && chat
	toggle := if !grant || access != 'shared' || slot.version != 1 || slot.value !in [
		'chat',
		'direct',
	] {
		''
	} else if on {
		'on'
	} else {
		'off'
	}
	pending := chat && !resolved
	return ChatComposer{toggle, pending, if pending || !grant {
		''
	} else if on {
		'people'
	} else {
		'agent'
	}}
}

pub fn (slot ChatSlot) submit(access string, grant bool, requested string) !string {
	mode := contracts.transcript_destination(grant, slot.version == 1 && slot.value == 'chat', access in [
		'shared',
		'solo',
	],
		access == 'shared', ['', 'agent', 'people'].index(requested))
	if mode == 0 {
		if grant && slot.composer(access, grant).pending { return error('Loading') }
		return error('Message unavailable')
	}
	return ['', 'agent', 'people'][mode]
}
