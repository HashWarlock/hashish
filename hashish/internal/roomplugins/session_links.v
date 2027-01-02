module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2

// The reverse index holds identifiers only. A conversation may have a
// tools or compaction choice without a model or machine of its own.
fn link_target(value json2.Any) []string {
	return [source_text(source_value(value, 'location'), 'machine'),
		source_text(source_value(value, 'model'), 'provider')]
}

fn (s &DeploymentState) link_seal(values []string) string {
	return model.sha(s.scope + '\x00link\x00' + values.join('\x00'))
}

fn (s &DeploymentState) link_changes(before SessionStored, book SessionBook) ![]SessionChange {
	mut old := map[string]json2.Any{}
	if before.roster != '' {
		old = source_value(source_body(before.roster)!, 'settings').as_map().clone()
		old[''] = source_body(before.profile)!
	}
	mut desired := book.settings.clone()
	desired[''] = book.profile
	mut writes := []SessionChange{}
	for id, _ in old {
		if id !in desired {
			writes << SessionChange{'DELETE FROM session_links WHERE session=? AND conversation=?', [
				before.id,
				id,
			], true}
		}
	}
	for id, value in desired {
		target := link_target(value)
		if id in old && link_target(model.field(old, id)) == target { continue }
		mut args := [before.id, id, before.agent, target[0], target[1]]
		args << s.link_seal(args)
		writes << SessionChange{'INSERT OR REPLACE INTO session_links(session,conversation,agent,machine,provider,checksum) VALUES(?,?,?,?,?,?)', args, false}
	}
	return writes
}

// The method selects a fixed index and ordering. No caller input is used
// as an SQL identifier. Access to this owner query is never delegated to workers.
pub fn (h PluginDeployment) session_references(method string, names []string) !string {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if names.len > 128 { return error(owner_invalid) }
	choices := method.starts_with('settingChoices.')
	where, order := match method {
		'agentChoices.byMachine', 'settingChoices.byMachine' {
			'machine', 'machine,session,conversation'
		}
		'agentChoices.byProvider', 'settingChoices.byProvider' {
			'provider', 'provider,session,conversation'
		}
		'agentChoices.ofWorkspaces' { 'session', 'session' }
		'settingChoices.ofAgentThings' { 'agent', 'agent,conversation' }
		else { return error(owner_invalid) }
	}
	if names.len == 0 { return '[]' }
	for name in names {
		if !(if where == 'session' { failure_label(name) } else { profile_label(name) }) {
			return error(owner_invalid)
		}
	}
	suffix := if choices { " AND conversation<>''" } else { " AND conversation=''" }
	query := 'SELECT session,conversation,agent,machine,provider,checksum FROM session_links WHERE ' + where +
		' IN (' + ('?,'.repeat(names.len - 1)) + '?)' + suffix + ' ORDER BY ' + order
	mut db := storage.private_sqlite_reader(s.root, deployment_file)!
	defer { db.close() }
	db.exec('BEGIN;')!
	s.work_authority(db)!
	rows := db.query_limited(query, names, 4096, 4194304)!
	mut result := []json2.Any{}
	for row in rows {
		if row.len != 6 { return error(owner_unavailable) }
		indexed := match where {
			'machine' { row[3] }
			'provider' { row[4] }
			'agent' { row[2] }
			else { row[0] }
		}
		if !contracts.session_link_choice(row[5] == s.link_seal(row[..5]), profile_label(row[2]),
			row[1] != '', choices, indexed in names) {
			return error(owner_unavailable)
		}
		result << json2.Any({
			'session':    json2.Any(row[0])
			'agentThing': row[2]
			'machine':    row[3]
			'provider':   row[4]
		})
	}
	if !s.granted() { return error(owner_forbidden) }
	return model.encode(result)
}
