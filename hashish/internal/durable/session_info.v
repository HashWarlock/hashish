module durable

// Read-only Session Info bridge. The open conversation host supplies all
// grants. Never take the caller's word for the session, ancestry or role.
import hashish.internal.contracts
import hashish.internal.model { field }
import json2

const info_unavailable = 'Session info unavailable'

// A fork can contain prompts from another conversation. Authorize the
// entire path even for a request that happens to fit on one local page.
// Going through the parent records avoids an entry scan on each check.
fn (r &ConversationRunner) info_allowed(room i64) bool {
	state := r.store.owner.projection.memory.state
	mut id := room
	for _ in 0 .. state.conversations.len {
		record := state.conversations[id] or { return false }
		row := record.as_map()
		if !r.host.authorize('session', r.store.owner.name) { return false }
		can_read := r.host.authorize('read', id.str())
		configure := can_read && r.host.authorize('configure', id.str())
		session := configure && r.host.authorize('session', r.store.owner.name)
		r.gate.lock()
		live := !r.closed
		r.gate.unlock()
		if !contracts.info_access(live, session, can_read, configure) { return false }
		if 'parent' !in row { return true }
		id = field(field(row, 'parent').as_map(), 'conversationId').i64()
		if id < 1 { return false }
	}
	return false
}

pub fn (s ConversationSession) info_active(room i64) bool {
	mut r := s.owner
	r.begin() or { return false }
	defer { r.finish() }
	return r.info_allowed(room)
}

// Read the newest limit entries strictly before the cursor, in trace order.
// A missing cursor starts from the newest entry. A row request never silently
// returns the preceding entry when the requested ID is absent.
pub fn (s ConversationSession) info_entries(room i64, before i64, limit int, exact i64) !json2.Any {
	if !contracts.info_page(limit, before) || exact < 0 || exact > jsonl_safe_max || (exact != 0 && (before != 0 || limit != 1)) {
		return error(info_unavailable)
	}
	mut r := s.owner
	r.begin() or { return error(info_unavailable) }
	defer { r.finish() }
	if !r.info_allowed(room) { return error(info_unavailable) }
	mut query := {
		'conversationId': json2.Any(room)
		'order':          json2.Any('descending')
	}
	if before > 0 { query['maxEntryId'] = before - 1 }
	if exact > 0 {
		query['minEntryId'] = exact
		query['maxEntryId'] = exact
	}
	page := r.store.query({
		'op':    json2.Any('scanEntries')
		'query': query
		'limit': limit
	}) or { return error(info_unavailable) }
	row := page.as_map()
	items := field(row, 'items').as_array()
	if !r.info_allowed(room) { return error(info_unavailable) }
	if exact > 0 {
		if items.len != 1 || field(items[0].as_map(), 'id').i64() != exact {
			return error(info_unavailable)
		}
		return items[0]
	}
	return {
		'items': json2.Any(items.reverse())
		'more':  json2.Any('next' in row)
	}
}

// Agent and context must come from the same commit. Do not expose private
// application metadata or unrelated conversations in this view.
pub fn (s ConversationSession) info_conversation(room i64) !json2.Any {
	mut r := s.owner
	r.begin() or { return error(info_unavailable) }
	defer { r.finish() }
	if !r.info_allowed(room) { return error(info_unavailable) }
	record := r.snapshot(room) or { return error(info_unavailable) }
	view := r.store.query({
		'op':             json2.Any('readContext')
		'conversationId': room
	}) or { return error(info_unavailable) }
	data := record.as_map()
	mut docs := field(data, 'documents').as_map().clone()
	docs.delete('vroom.metadata')
	if !r.info_allowed(room) { return error(info_unavailable) }
	return {
		'record': field(data, 'conversation')
		'agent':  field(data, 'agent')
		'docs':   json2.Any(docs)
		'view':   view
	}
}

fn info_rows(rows map[i64]json2.Any, room i64) []json2.Any {
	mut ids := []i64{}
	for id, item in rows {
		if field(item.as_map(), 'conversationId').i64() == room { ids << id }
	}
	ids.sort()
	mut values := []json2.Any{cap: ids.len}
	for id in ids { values << tail_snapshot(rows[id] or { continue }) }
	return values
}

pub fn (s ConversationSession) info_activity(room i64) !json2.Any {
	mut r := s.owner
	r.begin() or { return error(info_unavailable) }
	defer { r.finish() }
	if !r.info_allowed(room) { return error(info_unavailable) }
	state := r.store.owner.projection.memory.state
	tasks := info_rows(state.tasks, room)
	submissions := info_rows(state.submissions, room)
	_, usage := r.document(room, 'pi.usage', -1) or { return error(info_unavailable) }
	if !r.info_allowed(room) { return error(info_unavailable) }
	return {
		'tasks':       json2.Any(tasks)
		'submissions': json2.Any(submissions)
		'usage':       tail_snapshot(usage)
	}
}
