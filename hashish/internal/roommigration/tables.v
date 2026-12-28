module roommigration

import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field, strings_any }
import json2

struct Plan {
	step int
	name string
	key  string
	to   string
}

fn table_key(name string) string {
	return if name.contains(':') { name.all_after(':') } else { name }
}

fn compatible(before Table, after Table) bool {
	if before.key != after.key || before.columns.len != after.columns.len || after.version != 1 {
		return false
	}
	reshaped := {
		'2f5bb77499b59555': 'a5f5ba76dc5708f9'
		'0c9479eabb60661f': '62b0a44088acd60f'
	}
	for name, item in before.columns {
		if name !in after.columns { return false }
		a, b := item.as_map(), (after.columns[name] or { return false }).as_map()
		for key in ['type', 'optional', 'host'] {
			if field(a, key) != field(b, key) { return false }
		}
		if str_field(a, 'type') == 'json' {
			left, right := str_field(a, 'fingerprint'), str_field(b, 'fingerprint')
			if left != right && (left !in reshaped || reshaped[left] != right) { return false }
		}
	}
	return true
}

fn exact(entry Table, data map[string]json2.Any) bool {
	return str_field(data, 'state') == 'ready' && encode(field(data, 'version')) == entry.version.str()
		&& str_field(data, 'fingerprint') == entry.fingerprint
}

fn (s Store) plan_tables() ![]Plan {
	mut plans := []Plan{}
	for row in s.rows('SELECT name,definition FROM chord_tables ORDER BY name', [])! {
		name := row[0]
		if name.contains('\x00') || !name.contains(':') { return error(invalid) }
		key := table_key(name)
		record := object(strict_json(row[1])!)!
		if str_field(record, 'table') != name { return error(invalid) }
		before := s.info.pre.tables[key]
		to := if key == 'pi.things.secrets' { 'pi.things.records' } else { key }
		drop := key in ['pi.things.pending-secrets', 'pi.markdown-documents.versions']
		step := contracts.migration_table(key in s.info.pre.tables, key.starts_with('pi.'),
			before.origin == 'pi-roam', exact(before, record), drop,
			to in s.info.target.tables && compatible(before, s.info.target.tables[to]))
		if step == 0 {
			version := field(record, 'version').str()
			if str_field(record, 'state') == 'ready' && version in before.older
				&& before.older[version] == str_field(record, 'fingerprint') {
				return error(behind)
			}
			return error(unknown)
		}
		if step == 3 && name !in s.tables { return error(invalid) }
		if step != 1 { plans << Plan{step, name, key, to} }
	}
	return plans
}

fn (s Store) cells(plan Plan, before Table, column string, version int) ! {
	stamp := quoted(column + '$v')
	key := plan.key + '.' + column
	names := before.key.map(quoted(it))
	condition := names.map(it + '=?').join(' AND ')
	if s.exists('SELECT 1 FROM ' + quoted(plan.name) + ' WHERE (' + stamp + ' IS NULL) != (' +
		quoted(column) + ' IS NULL)', [])! {
		return error(invalid)
	}
	statement := 'SELECT ' + stamp + ',' + quoted(column) + ',' + names.join(',') +
		' FROM ' + quoted(plan.name) + ' WHERE ' + stamp + ' != ?'
	for row in s.rows(statement, [version.str()])! {
		from := row[0].int()
		if row[0] != from.str() || !contracts.migration_cell(from, version, key in readers) {
			return error(unknown)
		}
		value := legacy(key, strict_json(row[1])!, from)!
		mut bindings := [encode(value)]
		bindings << row[2..]
		s.one('UPDATE ' + quoted(plan.name) + ' SET ' + quoted(column) + '=? WHERE ' + condition, bindings)!
	}
}

fn (mut s Store) table(plan Plan) ! {
	name := quoted(plan.name)
	if plan.step == 2 {
		if plan.key == 'pi.things.pending-secrets' && plan.name in s.tables {
			if things('secrets') !in s.tables && s.exists('SELECT 1 FROM ' + name, [])! {
				return error(invalid)
			}
			if things('secrets') in s.tables {
				s.write('INSERT OR IGNORE INTO ' + quoted(things('secrets')) +
					' (token,thing,committed,owner,"$v") SELECT token,thing,0,\'pi.secrets\',1 FROM ' + name, [])!
			}
		}
		s.write('DROP TABLE IF EXISTS ' + name, [])!
		s.one('DELETE FROM chord_tables WHERE name=?', [plan.name])!
		s.lines << 'Removed an obsolete Pi table'
		return
	}
	before := s.info.pre.tables[plan.key]
	after := s.info.target.tables[plan.to]
	to := plan.name.all_before(':') + ':' + plan.to
	mut sets := [quoted('$v') + '=1']
	for column, item in before.columns {
		record := item.as_map()
		if str_field(record, 'type') != 'json' { continue }
		s.cells(plan, before, column, field(record, 'version').int())!
		stamp := quoted(column + '$v')
		v := field((after.columns[column] or { return error(invalid) }).as_map(), 'version').int()
		if v != 1 { return error(invalid) }
		sets << stamp + '=CASE WHEN ' + stamp + ' IS NULL THEN NULL ELSE 1 END'
	}
	s.write('UPDATE ' + name + ' SET ' + sets.join(','), [])!
	for index in s.rows("SELECT name FROM sqlite_master WHERE type='index' AND tbl_name=?", [plan.name])! {
		if index[0].starts_with(plan.name + ':') {
			s.write('DROP INDEX ' + quoted(index[0]), [])!
		}
	}
	if to != plan.name { s.write('ALTER TABLE ' + name + ' RENAME TO ' + quoted(to), [])! }
	mut indexes := map[string]json2.Any{}
	for index, columns in after.indexes {
		mut keys := columns.clone()
		for k in after.key {
			if k !in keys { keys << k }
		}
		s.write('CREATE INDEX ' + quoted(to + ':' + index) + ' ON ' + quoted(to) + ' (' +
			keys.map(quoted(it)).join(',') + ')', [])!
		indexes[index] = strings_any(columns)
	}
	record := json2.Any({
		'table':       json2.Any(to)
		'version':     after.version
		'state':       'ready'
		'columns':     after.columns
		'key':         strings_any(after.key)
		'fingerprint': after.fingerprint
		'indexes':     indexes
	})
	s.one('UPDATE chord_tables SET name=?,definition=? WHERE name=?', [to, encode(record), plan.name])!
	s.lines << plan.to + ' version ' + after.version.str()
}

fn (s Store) check_tables() ! {
	for row in s.rows('SELECT name,definition FROM chord_tables', [])! {
		key := table_key(row[0])
		if key !in s.info.target.tables {
			if key.starts_with('pi.') { return error(invalid) }
			continue
		}
		entry := s.info.target.tables[key]
		if entry.origin != 'pi-roam' { continue }
		data := object(strict_json(row[1])!)!
		if !exact(entry, data) || str_field(data, 'table') != row[0] || row[0] !in s.tables {
			return error(invalid)
		}
		mut checks := [quoted('$v') + ' != 1']
		for col, spec in entry.columns {
			if str_field(spec.as_map(), 'type') == 'json' { checks << quoted(col + '$v') + ' != 1' }
		}
		if s.exists('SELECT 1 FROM ' + quoted(row[0]) + ' WHERE ' + checks.join(' OR '), [])! {
			return error(invalid)
		}
	}
}
