module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2

// A single request owns the queue. Restarts discard the queue, never
// the committed prefix. Batch and position fence late responses and
// retries, even if the same conversation is subsequently restored.
@[noinit]
pub struct SubagentChange {
	visit &AgentVisit
	batch i64
	index int
}

pub fn (_ SubagentChange) str() string { return '[private subagent edit]' }

pub fn (p SubagentList) begin(key string, archive bool) !SubagentChange {
	return p.schedule(key, archive, false)
}

pub fn (p SubagentList) begin_all() !SubagentChange {
	return p.schedule('', true, true)
}

fn (p SubagentList) schedule(key string, archive bool, all bool) !SubagentChange {
	mut v := p.visit
	v.base.gate.lock()
	defer { v.base.gate.unlock() }
	v.access(true)!
	if !v.actions || v.order.len != 0 || v.batch >= 9007199254740991 {
		return error(owner_invalid)
	}
	if all {
		if v.done.len < 2 { return error(owner_invalid) }
		v.order = v.done.clone()
	} else {
		target := v.shown[key] or { return error(owner_invalid) }
		if target.archived == archive { return error(owner_invalid) }
		v.order = [target]
	}
	v.batch++
	v.cursor = 0
	v.bulk = all
	v.problem = ''
	return SubagentChange{v, v.batch, 0}
}

fn (c SubagentChange) current() bool {
	v := c.visit
	return !v.closed && c.batch == v.batch && c.index == v.cursor && c.index < v.order.len
}

// The transport may hold this request. Only apply() acts on it.
pub fn (c SubagentChange) request() !SubagentTarget {
	v := c.visit
	v.base.gate.lock()
	defer { v.base.gate.unlock() }
	if !c.current() { return error(owner_invalid) }
	v.access(true)!
	target := v.order[c.index]
	return SubagentTarget{...target, archived: !target.archived}
}

pub fn (c SubagentChange) cancel() bool {
	mut v := c.visit
	v.base.gate.lock()
	defer { v.base.gate.unlock() }
	if !c.current() { return false }
	v.order.clear()
	return true
}

// Zero or one successor. A refusal stops the rest of a bulk operation.
pub fn (c SubagentChange) apply() ![]SubagentChange {
	mut v := c.visit
	v.base.gate.lock()
	defer { v.base.gate.unlock() }
	if !c.current() { return error(owner_invalid) }
	v.write_archive(v.order[c.index]) or {
		v.order.clear()
		v.problem = 'Could not update this subagent. Refresh the list and try again.'
		return error(owner_forbidden)
	}
	v.cursor++
	if v.cursor == v.order.len {
		v.order.clear()
		return []SubagentChange{}
	}
	return [SubagentChange{v, c.batch, v.cursor}]
}

fn (v &AgentVisit) write_archive(target SubagentTarget) ! {
	s := v.base
	v.access(true)!
	s.current()!
	mut db := storage.private_sqlite_writer(s.root, deployment_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	s.work_authority(db)!
	before, mut book := s.read_profile(db, v.scope.session)!
	key := target.conversation
	found := book.list_target(before.id, key)!
	same := before.agent == v.scope.agent && found == target
	group := subagent_group(model.field(book.listed, key))
	grant := v.access(true)!
	if !contracts.sub_list_write(grant.archive, same, found.archived, !target.archived, v.bulk, group) {
		return error(owner_invalid)
	}
	book.edit('archive', {
		'conversation': json2.Any(key)
		'archived':     !target.archived
	})!
	apply_session_changes(db, s.changes(before, book, false)!)!
	v.access(true)!
	db.exec('COMMIT;')!
}
