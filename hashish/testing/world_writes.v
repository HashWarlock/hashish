module testing

import context
import encoding.utf8
import hashish.internal.model { encode, str_field }
import json2

// Server fixture operations. Only native test code sees this object.
// The page driver receives a LocalClient and cannot request these writes.
@[noinit]
pub struct StoreWrites {
	ctx context.Context
	cases CaseWaits
pub:
	store TestThings
	team string
}

fn world_maker() json2.Any {
	return { 'kind': json2.Any('plugin'), 'plugin': 'test.maker' }
}

fn world_id(value string) bool {
	return label(value) && value !in ['.', '..'] && !value.contains(':')
}

fn world_text(value string) bool {
	return thing_text(value) && utf8.validate_str(value) && value.runes().len <= 200
}

fn (w StoreWrites) write(method string, data map[string]json2.Any) !json2.Any {
	if !w.cases.active() { return error(page_unavailable) }
	raw := w.store.call(method, encode(data), w.ctx) or { return error(page_unavailable) }
	if !w.cases.active() { return error(page_unavailable) }
	return thing_json(raw)!
}

fn (w StoreWrites) create(method string, data map[string]json2.Any) !string {
	id := w.write(method, data)!
	if id !is string || !world_id(id.str()) { return error(page_unavailable) }
	return id.str()
}

fn (w StoreWrites) at(workspace string) !string {
	if workspace == '' { return w.team }
	if !world_id(workspace) { return error(page_unavailable) }
	return workspace
}

fn (w StoreWrites) make(method string, name string, kind string, parent string) !string {
	if !world_text(name) || !world_id(kind) { return error(page_unavailable) }
	return w.create(method, {
		'kind': json2.Any(kind)
		'name': name
		'workspace': w.at(parent)!
		'input': map[string]json2.Any{}
		'by': world_maker()
	})!
}

pub fn (w StoreWrites) thing(name string, kind string, workspace string) !string {
	return w.make('make', name, kind, workspace)!
}

pub fn (w StoreWrites) workspace(name string, parent string, kind string) !string {
	return w.make('makeWorkspace', name, if kind == '' { 'pi.test-places.place' } else { kind }, parent)!
}

fn world_party(kind string, id string) string {
	return encode({ 'kind': json2.Any(kind), kind: json2.Any(id) })
}

fn (w StoreWrites) create_person(name string) !string {
	if !world_text(name) { return error(page_unavailable) }
	return w.create('createPerson', { 'name': json2.Any(name), 'madeBy': world_maker() })!
}

pub fn (w StoreWrites) person(name string, workspace string) !string {
	place := w.at(workspace)!
	id := w.create_person(name)!
	w.role(world_party('person', id), 'editor', place, '')!
	return id
}

pub fn (w StoreWrites) group(name string, workspace string) !string {
	place := w.at(workspace)!
	if !world_text(name) { return error(page_unavailable) }
	id := w.create('makeGroup', {
		'name': json2.Any(name)
		'managedBy': { 'kind': json2.Any('people') }
	})!
	w.role(world_party('group', id), 'editor', place, '')!
	return id
}

// An empty role removes an override. 'none' creates a denial.
pub fn (w StoreWrites) role(party string, role string, workspace string, thing string) ! {
	row := thing_args(party)!
	thing_key(row, true)!
	if role !in ['', 'none', 'viewer', 'participant', 'editor', 'admin'] {
		return error(page_unavailable)
	}
	mut data := {
		'workspace': json2.Any(w.at(workspace)!)
		'party': row
	}
	if thing != '' {
		if !world_id(thing) { return error(page_unavailable) }
		data['thing'] = thing
	}
	if role == '' {
		w.write('unsetRole', data)!
	} else {
		data['by'] = world_maker()
		data['role'] = role
		data['source'] = world_maker()
		w.write('setRole', data)!
	}
}

pub fn (w StoreWrites) hide(thing string, workspace string) ! {
	if !world_id(thing) { return error(page_unavailable) }
	w.write('setSwitch', {
		'workspace': json2.Any(w.at(workspace)!)
		'item': { 'kind': json2.Any('thing'), 'thing': thing }
		'shown': false
	})!
}

pub fn (w StoreWrites) rename(id string, name string) ! {
	if !w.cases.active() || !world_id(id) || !world_text(name) { return error(page_unavailable) }
	rows := w.store.read('workspace', encode({ 'workspace': json2.Any(id) }), w.ctx) or {
		return error(page_unavailable)
	}
	if rows.len == 0 {
		w.write('rename', { 'thing': json2.Any(id), 'name': name })!
	} else {
		if str_field(thing_args(rows[0])!, 'workspace') != id { return error(page_unavailable) }
		w.write('renameWorkspace', { 'workspace': json2.Any(id), 'name': name })!
	}
}
