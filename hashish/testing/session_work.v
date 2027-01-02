module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.roomplugins
import json2

pub type SessionReport = roomplugins.WorkReport
pub type SessionWork = roomplugins.SessionWork
pub type SessionReply = roomplugins.WorkReply

const work_prefix = 'sessionWork/'

// The directory removes the grant-bearing Thing immediately. Its worker
// identity survives in this private row until every deletion hook succeeds.
pub struct SessionRecord {
pub:
	agent    string
	work     SessionWork
	retiring bool
}

fn (mut v PeopleView) put_session(session string, record SessionRecord) {
	w := record.work
	v.docs[work_prefix + session] = json2.Any({
		'agent':         json2.Any(record.agent)
		'retiring':      record.retiring
		'owners':        v.config.session_cleanups.map(json2.Any(it))
		'incarnation':   w.incarnation
		'seq':           w.seq
		'run':           w.run
		'busy':          w.busy
		'active':        w.active
		'wakeAt':        w.wake_at
		'lastMessageAt': w.last_message_at
		'answeredAt':    w.answered_at
	})
}

fn (v &PeopleView) session_record(session string) !SessionRecord {
	row := v.row(work_prefix + session)!
	if !v.config.session_agents || row.len != 11 || !directory_id(session)
		|| field(row, 'owners') != json2.Any(v.config.session_cleanups.map(json2.Any(it)))
		|| field(row, 'active') !is bool || field(row, 'retiring') !is bool
		|| field(row, 'incarnation') !is string {
		return error(unavailable)
	}
	agent := str_field(row, 'agent')
	busy := people_time(field(row, 'busy'))!
	work := SessionWork{
		incarnation:     str_field(row, 'incarnation')
		seq:             people_time(field(row, 'seq'))!
		run:             str_field(row, 'run')
		busy:            int(busy)
		active:          field(row, 'active') == json2.Any(true)
		wake_at:         people_time(field(row, 'wakeAt'))!
		last_message_at: people_time(field(row, 'lastMessageAt'))!
		answered_at:     people_time(field(row, 'answeredAt'))!
	}
	retiring := field(row, 'retiring') == json2.Any(true)
	if !directory_id(agent) || agent == session || busy > max_int || !work.valid() {
		return error(unavailable)
	}
	if retiring {
		if v.known(session) || 'thing/' + agent in v.docs || session in v.config.workspaces {
			return error(unavailable)
		}
	} else if v.item_home(agent) != session || v.row_kind(agent) != session_agent_kind {
		return error(unavailable)
	}
	return SessionRecord{agent, work, retiring}
}

// Upgrade an existing fixed agent from before work reports were stored.
// A missing report is idle. Never infer removal from a missing report.
fn (mut v PeopleView) upgrade_session_work() ! {
	if !v.config.session_agents { return }
	for key in v.docs.keys() {
		if !key.starts_with('thing/') { continue }
		row := v.row(key)!
		if str_field(row, 'kind') != session_agent_kind { continue }
		session := str_field(row, 'workspace')
		if work_prefix + session !in v.docs {
			v.put_session(session, SessionRecord{ agent: key.all_after('/') })
		}
	}
}

fn (mut v PeopleView) detach_worker(agent string) ! {
	if v.row_kind(agent) != session_agent_kind { return }
	session := v.item_home(agent)
	row := v.session_record(session)!
	if row.agent != agent || row.retiring { return error(unavailable) }
	v.put_session(session, SessionRecord{ ...row, retiring: true })
}

// A server-only diagnostic. A retired session is never reachable from
// the signed directory APIs even when its final deletion needs a retry.
pub fn (t TestThings) session_record(session string, ctx context.Context) !SessionRecord {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !directory_id(session) || !d.delivery_live(ctx) || !d.host.allows_hooks('pi.sessions') {
		return error(unavailable)
	}
	v := d.load(false)!
	if work_prefix + session !in v.docs { return SessionRecord{} }
	return v.session_record(session)!
}

// The runtime issues the handle to this worker. Neither the target nor
// the incarnation comes from the report. New hosts require new handles.
@[noinit]
pub struct SessionPublisher {
	directory   &PeopleDirectory
	actor       Actor
	incarnation string
	runner      &SessionPass
}

pub fn (t TestThings) session_publisher(header string, incarnation string) !SessionPublisher {
	d := t.service.directory or { return error(unavailable) }
	actor := Host{ instance: t.instance }.authenticate(header) or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	p := d.sessions.pass or { return error(unavailable) }
	if !directory_id(actor.id) || !session_name(incarnation) || !d.host.signed_worker(actor)
		|| !p.live() || actor.id !in d.readers.agents {
		return error(unavailable)
	}
	return SessionPublisher{d, actor, incarnation, p}
}

fn (p SessionPublisher) permitted() bool {
	return p.runner.live() && p.directory.host.signed_worker(p.actor)
}

fn (p SessionPublisher) current() bool {
	return p.runner.hooks.current(p.actor.id) == p.incarnation
}

// Recheck the trusted worker table inside the Chord commit, after a
// concurrent handoff could have retired this publisher.
fn (p SessionPublisher) check_commit() ! {
	if !contracts.session_report_commit(3, p.runner.live(), p.directory.host.signed_worker(p.actor),
		p.current(), !p.directory.registry.closed) {
		return error('stale_worker')
	}
}

pub fn (p SessionPublisher) report(report SessionReport, ctx context.Context) !SessionReply {
	d := p.directory
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || !p.permitted() { return error(unavailable) }
	mut v := d.load(false)!
	session := p.actor.id
	if work_prefix + session !in v.docs { return SessionReply{ kind: 'gone' } }
	row := v.session_record(session)!
	if row.retiring { return SessionReply{ kind: 'gone' } }
	reply, work := row.work.observe(p.incarnation, p.current(), roomplugins.WorkReport(report))!
	if reply.kind != 'applied' { return SessionReply(reply) }
	v.put_session(session, SessionRecord{ ...row, work: SessionWork(work) })
	v.publisher = p
	v.validate()!
	d.publish(v, ctx) or {
		if err.msg() == 'stale_worker' { return SessionReply{ kind: 'stale' } }
		return err
	}
	return SessionReply(reply)
}
