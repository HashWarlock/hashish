module roommigration

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

fn (s Store) drop_doc(id string) ! {
	s.write('DELETE FROM chord_revisions WHERE document_id=?', [id])!
	s.one('DELETE FROM chord_documents WHERE id=?', [id])!
}

// The last base supersedes earlier deltas. Build its successor before
// deleting anything. The enclosing transaction covers the whole store.
fn (s Store) rebase(id string, name string, version int, after Definition) ! {
	history := s.rows('SELECT seq,kind,content FROM chord_revisions WHERE document_id=? ORDER BY seq', [id])!
	mut last := -1
	for i, r in history {
		if r[1] == 'base' { last = i }
	}
	if last < 0 && history.len != 0 { return error(invalid) }
	if last >= 0 {
		mut current := strict_json(history[last][2])!
		for r in history[last + 1..] {
			ops := strict_json(r[2])!
			if r[1] != 'delta' || ops !is []json2.Any { return error(invalid) }
			current = chord.apply_delta(current, ops.as_array())!
		}
		value := legacy(name, current, version)!
		s.write('DELETE FROM chord_revisions WHERE document_id=?', [id])!
		s.one("INSERT INTO chord_revisions(document_id,seq,kind,version,content)
			VALUES(?,?,'base',?,?)", [id, history.last()[0], after.version.str(), encode(value)])!
	}
	s.one('UPDATE chord_documents SET version=?,fingerprint=?,revision=revision+1 WHERE id=?',
		[after.version.str(), after.fingerprint, id])!
}

fn (s Store) job(id string, name string) ! {
	before := s.info.pre.jobs[name]
	after := s.info.target.jobs[name]
	step := contracts.migration_job(name in s.info.pre.jobs, name in s.info.target.jobs,
		before.fingerprint == after.fingerprint, name == 'pi.things.made', before.version == after.version)
	if step == 1 { return }
	if step == 2 {
		s.drop_doc(id)!
		return
	}
	for row in s.rows("SELECT seq,content FROM chord_revisions WHERE document_id=? AND kind='base'", [id])! {
		mut run := object(strict_json(row[1])!)!
		run['version'] = after.version
		run['fingerprint'] = after.fingerprint
		if 'args' in run { run['args'] = plugin_sources(run['args']!)! }
		s.one('UPDATE chord_revisions SET content=? WHERE document_id=? AND seq=?',
			[encode(run), id, row[0]])!
	}
}

fn (mut s Store) documents(converting bool) ! {
	for row in s.rows('SELECT id,namespace,kind,history,version,fingerprint FROM chord_documents ORDER BY id', [])! {
		id, namespace, kind := row[0], row[1], row[2]
		if namespace == 'chord.jobs' {
			if converting { s.job(id, kind)! }
			continue
		}
		durable := namespace !in ['chord', 'chord.job-states']
		mut name := kind
		if namespace == 'chord.job-states' && kind in s.info.pre.jobs {
			if kind !in s.info.target.jobs {
				if !converting { return error(invalid) }
				s.drop_doc(id)!
				continue
			}
			state := s.info.pre.jobs[kind].state
			if state != '' { name = state }
		}
		before := if durable {
			s.info.pre.durable_documents[name]
		} else {
			s.info.pre.documents[name]
		}
		after := if durable {
			s.info.target.durable_documents[name]
		} else {
			s.info.target.documents[name]
		}
		version := row[4].int()
		if !converting {
			if after.origin == 'pi-roam' && (version != after.version || (!durable && row[5] != after.fingerprint)) {
				return error(invalid)
			}
			continue
		}
		if before.origin == '' && !durable && kind.starts_with('pi.') {
			s.drop_doc(id)!
			continue
		}
		if before.origin != 'pi-roam' { continue }
		step := contracts.migration_document(version, before.version, durable || row[5] == before.fingerprint,
			name in readers, durable && row[3] == 'rewindable', after.origin == 'pi-roam')
		if step == 0 || row[4] != version.str() { return error(unknown) }
		if step == 2 {
			s.rebase(id, name, version, after)!
		} else {
			s.one('UPDATE chord_documents SET version=?,fingerprint=? WHERE id=?',
				[after.version.str(), after.fingerprint, id])!
			s.write('UPDATE chord_revisions SET version=? WHERE document_id=?', [
				after.version.str(),
				id,
			])!
		}
	}
}

const tasks_table = 'pi.harness.durable:tasks'

fn (s Store) tasks(write bool) ! {
	if tasks_table !in s.tables { return }
	for name, entry in s.info.pre.durable_tasks {
		if entry.origin != 'pi-roam' { continue }
		if !write {
			for row in s.rows("SELECT status, coalesce(json_extract(record,'$.version'),'') FROM " + quoted(tasks_table) +
				' WHERE kind=?', [name])! {
				if !contracts.migration_task(row[0] == 'terminal', row[1].int(), entry.version)
					|| (row[0] != 'terminal' && row[1] != entry.version.str()) {
					return error(live_task)
				}
			}
			continue
		}
		after := s.info.target.durable_tasks[name]
		if after.version != 0 && after.version != entry.version {
			s.write('UPDATE ' + quoted(tasks_table) + " SET record=json_set(record,'$.version',CAST(? AS INTEGER)) WHERE kind=?",
				[after.version.str(), name])!
		}
	}
}

fn plugin_name(name string) string {
	if name.starts_with('synced-groups/') || name.starts_with('enrollment/') { return 'pi.things' }
	return 'pi.sign-in'
}

fn plugin_sources(value json2.Any) !json2.Any {
	if value is []json2.Any {
		mut items := []json2.Any{}
		for item in value.as_array() { items << plugin_sources(item)! }
		return json2.Any(items)
	}
	if value !is map[string]json2.Any { return value }
	mut row := object(value)!
	if str_field(row, 'kind') == 'provider' && field(row, 'name') is string {
		name := str_field(row, 'name')
		return json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': plugin_name(name)
			'name':   name
		})
	}
	for k, v in row { row[k] = plugin_sources(v)! }
	return json2.Any(row)
}
