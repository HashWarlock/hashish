module roommigration

import hashish.internal.model { encode }

fn things(name string) string {
	return 'pi.things.store:pi.things.' + name
}

struct Sources {
	table string
	cells []string
	keys  []string
}

const sources = [
	Sources{'things', ['madeBy'], ['madeByKey']},
	Sources{'workspaces', ['madeBy'], ['madeByKey']},
	Sources{'persons', ['madeBy'], ['madeByKey']},
	Sources{'groups', ['managedBy'], ['managedByKey']},
	Sources{'group-members', ['source'], ['sourceKey', 'byKey']},
	Sources{'roles', ['source', 'by'], ['sourceKey', 'byKey']},
	Sources{'elevations', ['by'], []},
	Sources{'invites', ['by'], ['byKey']},
	Sources{'requests', ['by'], ['byKey']},
]

fn (s Store) providers(converting bool) ! {
	for source in sources {
		table := things(source.table)
		if table !in s.tables { continue }
		for key in source.keys {
			column := quoted(key)
			for row in s.rows('SELECT DISTINCT ' + column + ' FROM ' + quoted(table) +
				' WHERE ' + column + " LIKE 'provider/%'", [])! {
				if !converting { return error(invalid) }
				name := row[0]['provider/'.len..]
				s.write('UPDATE ' + quoted(table) + ' SET ' + column + '=? WHERE ' + column + '=?',
					['plugin/' + plugin_name(name) + '/' + name, row[0]])!
			}
		}
		for cell in source.cells {
			column := quoted(cell)
			for row in s.rows('SELECT DISTINCT ' + column + ' FROM ' + quoted(table) +
				' WHERE json_extract(' + column + ",'$.kind')='provider'", [])! {
				if !converting { return error(invalid) }
				value := plugin_sources(strict_json(row[0])!)!
				s.write('UPDATE ' + quoted(table) + ' SET ' + column + '=? WHERE ' + column + '=?',
					[encode(value), row[0]])!
			}
		}
	}
}

// Apply the pre-reset open-time steps before changing any table shape.
// Durable tasks, catalogs and preferences contain independent version
// fields inside a record or column and require separate rewrites.
fn (s Store) prepare_data() ! {
	providers := 'pi.providers.model-providers:pi.providers.model-providers'
	configs := 'pi.providers.model-providers:pi.providers.configs'
	if providers in s.tables {
		for r in s.rows('SELECT provider FROM ' + quoted(providers) + " WHERE keyFrom='secret' AND token=''", [])! {
			s.write('DELETE FROM ' + quoted(providers) + ' WHERE provider=?', [r[0]])!
			if configs in s.tables {
				s.write('DELETE FROM ' + quoted(configs) + ' WHERE provider=?', [r[0]])!
			}
		}
	}
	if things('roles') in s.tables {
		s.write('DELETE FROM ' + quoted(things('roles')) + " WHERE sourceKey='system/maker' AND partyKey LIKE 'agent/%'", [])!
	}
	records := 'pi.plugin-state.store:pi.plugin-state.source-records'
	marks := 'pi.plugin-state.store:pi.plugin-state.source-revisions'
	if records in s.tables && marks in s.tables && !s.exists('SELECT 1 FROM ' + quoted(marks), [])! {
		s.write('INSERT INTO ' + quoted(marks) + ' (at,last,"$v") SELECT \'last\',max(revision),1 FROM ' +
			quoted(records) + ' HAVING max(revision) IS NOT NULL', [])!
	}
	s.providers(true)!
	for name in ['pi.backup.store:pi.backup.sessions', 'pi.backup.catch-up:pi.backup.caught-up'] {
		if name in s.tables { s.write('DELETE FROM ' + quoted(name), [])! }
	}
	for row in s.rows("SELECT id FROM chord_documents WHERE kind='pi.backup.counts'", [])! {
		s.drop_doc(row[0])!
	}
}

fn (m Manifest) summary(name string) Form {
	form := m.kinds[name].summary
	if form.version != 0 { return form }
	return m.workspace_kinds[name].summary
}

fn (s Store) forms() ! {
	table := quoted(things('kind-forms'))
	for row in s.rows("SELECT kind,version,coalesce(json_extract(ticks,'$.version'),'') FROM " + table, [])! {
		kind := row[0]
		old := s.info.pre.summary(kind)
		new := s.info.target.summary(kind)
		if old.version > 0 && new.version > 0 && row[1] != '0' {
			s.write('UPDATE ' + table + ' SET version=?,fingerprint=? WHERE kind=?',
				[new.version.str(), new.fingerprint, kind])!
		}
		version := s.info.target.kinds[kind].version
		if version > 0 && row[2] == s.info.pre.kinds[kind].version.str() && row[2] != version.str() {
			s.write('UPDATE ' + table + " SET ticks=json_set(ticks,'$.version',CAST(? AS INTEGER)) WHERE kind=?",
				[version.str(), kind])!
		}
	}
}

fn (s Store) summaries(table string, id string) ! {
	name := quoted(table)
	for row in s.rows('SELECT DISTINCT kind FROM ' + name + ' WHERE summaryVersion>0', [])! {
		kind := row[0]
		before := s.info.pre.summary(kind)
		after := s.info.target.summary(kind)
		if before.version == 0 || after.version == 0 { continue }
		for old in s.rows('SELECT ' + id + ',summary,summaryVersion FROM ' + name +
			' WHERE kind=? AND summaryVersion>0 AND summaryVersion<?', [kind, before.version.str()])! {
			value := if kind == 'pi.sessions.session' {
				encode(legacy(kind, strict_json(old[1])!, old[2].int())!)
			} else {
				'null'
			}
			version := if value == 'null' { '0' } else { after.version.str() }
			s.one('UPDATE ' + name + ' SET summary=?,summaryVersion=? WHERE ' + id + '=?',
				[value, version, old[0]])!
		}
		s.write('UPDATE ' + name + ' SET summaryVersion=? WHERE kind=? AND summaryVersion=?',
			[after.version.str(), kind, before.version.str()])!
	}
}

fn (s Store) stamps() ! {
	if things('kind-forms') in s.tables { s.forms()! }
	for key in ['thing', 'workspace'] {
		table := things(key + 's')
		if table in s.tables { s.summaries(table, key)! }
	}
	for name, entry in s.info.pre.requests {
		target := s.info.target.requests[name]
		if target.version == 0 || target.version == entry.version { continue }
		if things('request-forms') in s.tables {
			s.write('UPDATE ' + quoted(things('request-forms')) +
				' SET version=?,fingerprint=? WHERE type=? AND version=?',
				[target.version.str(), target.fingerprint, name, entry.version.str()])!
		}
		if things('requests') in s.tables {
			op := if name == 'pi.things.thing' { '<=' } else { '=' }
			s.write('UPDATE ' + quoted(things('requests')) + ' SET version=? WHERE type=? AND version' + op + '?',
				[target.version.str(), name, entry.version.str()])!
		}
	}
	preferences := 'pi.preferences.store:pi.preferences.values'
	if preferences !in s.tables { return }
	table := quoted(preferences)
	for name, entry in s.info.pre.preferences {
		after := s.info.target.preferences[name]
		if after.version == 0 || after.version == entry.version { continue }
		if name == 'pi.commands.keys' {
			for row in s.rows('SELECT person,value,version FROM ' + table + ' WHERE key=? AND version<?',
				[name, entry.version.str()])! {
				value := legacy(name, strict_json(row[1])!, row[2].int())!
				s.one('UPDATE ' + table + ' SET value=?,version=? WHERE person=? AND key=?',
					[encode(value), entry.version.str(), row[0], name])!
			}
		}
		s.write('UPDATE ' + table + ' SET version=? WHERE key=? AND version=?',
			[after.version.str(), name, entry.version.str()])!
	}
}
