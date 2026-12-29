module testing

import context
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, str_field }
import json2

// Each declaration describes a flat object. A trailing ? makes a field optional.
// Migrations take strict JSON, run on read and never rewrite the stored row.
pub struct RowSummary {
pub:
	kind    string
	version int
	fields  map[string]string
	migrate ?fn (string, int) !string
}

const summary_kinds = ['test.noted', 'test.chat', 'test.area', 'test.session', 'test.board']
const attention_values = ['none', 'working', 'needs-you', 'failed']

fn (s RowSummary) fingerprint() !string {
	if s.kind !in summary_kinds || s.fields.len > 128 || (s.version > 1 && s.migrate == none) {
		return error(unavailable)
	}
	for name, scalar in s.fields {
		if !thing_text(name) || scalar.all_before_last('?') !in ['boolean', 'integer', 'string',
			'number', 'nonempty', 'json'] {
			return error(unavailable)
		}
	}
	return digest(thing_json(json2.encode(s.fields))!)
}

fn (s RowSummary) accepts(value json2.Any) bool {
	if value !is map[string]json2.Any { return false }
	for key, scalar in s.fields {
		if key !in value && scalar.ends_with('?') { continue }
		if !scalar_value(scalar.all_before_last('?'), field(value, key)) { return false }
	}
	for key, _ in value {
		if key !in s.fields { return false }
	}
	return true
}

pub fn (t TestThings) register_summary(spec RowSummary, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut v := d.load(false)!
	if v.stage_form(spec)! {
		v.validate()!
		d.publish(v, ctx)!
	}
	d.activate_form(spec)
}

fn (mut v PeopleView) stage_form(spec RowSummary) !bool {
	fingerprint := spec.fingerprint()!
	key := 'form/' + spec.kind
	prior := if doc := v.docs[key] { doc.as_map() } else { map[string]json2.Any{} }
	if !contracts.summary_registration(field(prior, 'version').int(), spec.version, str_field(prior, 'fingerprint') == fingerprint, spec.migrate != none) {
		return error(unavailable)
	}
	// Rebinding an unchanged form must not manufacture a Chord revision.
	// The registration check above already established the same fingerprint.
	if field(prior, 'version').int() != spec.version {
		v.docs[key] = json2.Any({
			'kind':        json2.Any(spec.kind)
			'version':     spec.version
			'fingerprint': fingerprint
		})
		return true
	}
	return false
}

fn (d &PeopleDirectory) activate_form(spec RowSummary) u64 {
	mut settings := d.settings
	settings.summaries[spec.kind] = RowSummary{ ...spec, fields: spec.fields.clone() }
	settings.reset_reports(spec.kind)
	d.notify_form(spec.kind)
	return settings.epochs[spec.kind]
}

fn (mut settings RowSettings) reset_reports(kind string) {
	for k in settings.failures.keys() {
		if k.starts_with(kind + '/') { settings.failures.delete(k) }
	}
	settings.migrated.clear()
	settings.generation++
	settings.epochs[kind] = settings.generation
}

pub fn (t TestThings) drop_summary(kind string, ctx context.Context) ! {
	if kind !in summary_kinds { return error(unavailable) }
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || thing_cancelled(ctx) { return error(unavailable) }
	mut settings := d.settings
	settings.summaries.delete(kind)
	settings.reset_reports(kind)
	d.notify_form(kind)
}

fn (v &PeopleView) row_kind(id string) string {
	if doc := v.docs['thing/' + id] { return str_field(doc.as_map(), 'kind') }
	if v.known(id) { return str_field(v.workspace_row(id), 'kind') }
	return ''
}

fn (v &PeopleView) fact_row(id string) !map[string]json2.Any {
	if facts := v.docs['facts/' + id] { return facts.as_map().clone() }
	line := if v.known(id) { v.workspace_row(id) } else { v.row('thing/' + id)! }
	return {
		'row':            json2.Any(id)
		'kind':           field(line, 'kind')
		'touchedAt':      field(line, 'madeAt')
		'attention':      'none'
		'summary':        json2.null
		'summaryVersion': 0
		'fingerprint':    ''
	}
}

fn (d &PeopleDirectory) set_facts(mut v PeopleView, args map[string]json2.Any) !json2.Any {
	return v.write_facts(args, d.settings.summaries)!
}

fn (mut v PeopleView) write_facts(args map[string]json2.Any, forms map[string]RowSummary) !json2.Any {
	id := str_field(args, 'row')
	kind := str_field(args, 'kind')
	mut row := v.fact_row(id)!
	for key in args.keys() {
		if key !in ['row', 'kind', 'attention', 'touchedAt', 'summary'] {
			return error(unavailable)
		}
		if key in ['touchedAt', 'attention'] { row[key] = field(args, key) }
	}
	people_time(field(row, 'touchedAt'))!
	mut current := false
	mut valid := false
	if 'summary' in args {
		declaration := forms[kind] or { return error(unavailable) }
		form := v.row('form/' + kind)!
		fingerprint := declaration.fingerprint()!
		current = field(form, 'version').int() == declaration.version && str_field(form, 'fingerprint') == fingerprint
		valid = declaration.accepts(field(args, 'summary'))
		row['summary'] = field(args, 'summary')
		row['summaryVersion'] = json2.Any(declaration.version)
		row['fingerprint'] = json2.Any(fingerprint)
	}
	if !contracts.fact_update(kind != '' && kind == v.row_kind(id), str_field(row, 'attention') in attention_values, 'summary' in args, current, valid) {
		return error(unavailable)
	}
	v.docs['facts/' + id] = json2.Any(row)
	return json2.Any(json2.null)
}

fn (s RowSummary) resolve(row map[string]json2.Any) !json2.Any {
	version := field(row, 'summaryVersion').int()
	raw := field(row, 'summary')
	action := contracts.summary_read(true, version, s.version, str_field(row, 'fingerprint') == s.fingerprint()!, s.migrate != none)
	mut summary := raw
	if action == 0 { return json2.Any(json2.null) }
	if action == 2 {
		migrate := s.migrate or { return error(unavailable) }
		summary = thing_json(migrate(encode(raw), version)!)!
	}
	if !s.accepts(summary) { return error(unavailable) }
	return summary
}

pub fn (t TestThings) summary_failures() !int {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() { return error(unavailable) }
	return d.settings.failures.len
}

// Snapshot the last successful publication under the directory lease.
// Release it before invoking a plugin. A registry change invalidates the read.
fn (t TestThings) read_facts(ids []string, raw bool, ctx context.Context) ![]string {
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	if ids.len > 4096 { return error(unavailable) }
	d.gate.lock()
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx) {
		d.gate.unlock()
		return error(unavailable)
	}
	generation := d.settings.generation
	serial := d.settings.serial
	mut memo := map[string]json2.Any{}
	if !raw && d.settings.migrated.len > 0 {
		for id in ids {
			if value := d.settings.migrated[id] { memo[id] = value }
		}
	}
	defs := d.settings.summaries.clone()
	view := PeopleView{ config: d.config, docs: d.settings.cache }
	d.gate.unlock()
	mut out := []string{}
	mut failed := []string{}
	for id in ids {
		at := if view.known(id) { id } else { view.item_home(id) }
		if at == '' || (!raw && !view.live_place(at)) { continue }
		mut row := view.fact_row(id)!
		kind := str_field(row, 'kind')
		if !raw {
			mut value := json2.Any(json2.null)
			if remembered := memo[id] {
				value = remembered
			} else if declaration := defs[kind] {
				value = declaration.resolve(row) or {
					failed << kind + '/' + id
					json2.Any(json2.null)
				}
				version := field(row, 'summaryVersion').int()
				if version > 0 && version < declaration.version { memo[id] = value }
			}
			row['summary'] = value
			row.delete('summaryVersion')
		} else {
			row.delete('row')
		}
		row.delete('fingerprint')
		row.delete('kind')
		out << encode(json2.Any(row))
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	mut settings := d.settings
	if d.registry.closed || !host.live() || thing_cancelled(ctx) || generation != settings.generation {
		return error(unavailable)
	}
	if serial == settings.serial {
		for key in failed { settings.failures[key] = true }
		for id, value in memo { settings.migrated[id] = value }
	}
	return out
}

pub fn (t TestThings) facts_of(rows []string, ctx context.Context) ![]string {
	return t.read_facts(rows, false, ctx)!
}

pub fn (t TestThings) stored_facts(row string, ctx context.Context) !string {
	values := t.read_facts([row], true, ctx)!
	if values.len != 1 { return error(unavailable) }
	return values[0]
}
