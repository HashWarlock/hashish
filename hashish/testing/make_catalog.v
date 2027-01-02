module testing

import context
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.roomplugins
import hashish.internal.roomroles
import json2
import rand

pub const make_request_type = 'pi.things.thing'

// Only opt-in pending hooks retain nonsecret item input across restarts.
// Legacy notifications receive IDs and attempt counts.
pub struct MakePreparation {
pub:
	thing     string
	request   string
	workspace string
	kind      string
	name      string
	person    string
	input     string
	prepared  string
}

pub struct MakeKind {
	contribution string = rand.uuid_v4()
pub:
	workspace_owner string = 'pi.things'
	people             bool // Enable signed creation for people through the workspace editor.
	name               string
	at_least           string = 'editor'
	input_schema       string = request_empty_schema
	implements_name    string
	version            int = 1
	fingerprint        string
	single             bool
	applies_only_below bool
	runs               ?URLPreparation
	pending            ?PendingHook
	workspace_gone     ?fn (string, context.Context) !
	making             ?fn (MakePreparation, context.Context) !
	deleted            ?fn (string, context.Context) !
	made               ?fn (MadeTask, context.Context) !
}

pub struct MakeInterface {
pub:
	name     string
	versions map[int]string
}

struct MakeEntry {
	registration u64
	kind         MakeKind
	full         durable.RequestSchema
	partial      durable.RequestSchema
	minimum      int
}

struct MakeCatalog {
	generation u64
	kinds      map[string]MakeEntry
	faces      map[string]map[int]string
}

fn make_kind_name(name string) bool {
	if !name.contains('.') { return false }
	full := roomplugins.plugin_member(name.all_before_last('.'), name.all_after_last('.')) or { return false }
	return full == name
}

// Install a complete snapshot. Replacing a hook during preparation
// invalidates that preparation, even when its visible name is unchanged.
pub fn (t TestThings) bind_make_kinds(kinds []MakeKind, interfaces []MakeInterface, ctx context.Context) ! {
	t.install_make_kinds(kinds, interfaces, false, ctx)!
}

// Replace only this plugin declaration. Retain the identities of other
// registrations, including ones currently running a preparation.
pub fn (t TestThings) bind_make_kind(kind MakeKind, ctx context.Context) ! {
	t.install_make_kinds([kind], [], true, ctx)!
}

fn (t TestThings) install_make_kinds(kinds []MakeKind, interfaces []MakeInterface, patch bool, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	if kinds.len > 512 || interfaces.len > 512 { return error('invalid/makeCatalog') }
	mut faces := map[string]map[int]string{}
	mut entries := map[string]MakeEntry{}
	for face in interfaces {
		if !make_kind_name(face.name) || face.name in faces || face.versions.len > 256 {
			return error('invalid/makeCatalog')
		}
		for number, identity in face.versions {
			if number < 1 || identity == '' { return error('invalid/makeCatalog') }
		}
		faces[face.name] = face.versions.clone()
	}
	for k in kinds {
		if k.workspace_gone != none && (!label(k.workspace_owner) || !d.host.allows_hooks(k.workspace_owner)) {
			return error('invalid/makeCatalog')
		}
		rank := roomroles.ranks.index(k.at_least)
		if d.config.radius && k.name in [radius_account, 'pi.radius.models'] { return error('invalid/makeCatalog') }
		if !make_kind_name(k.name) || k.name in entries || rank < 1 || rank > 4
			|| (k.people && (workspace_maker(k.name) || k.name in making_items
				|| (k.name in make_options && (k.name != 'test.seeded' || rank != 3))
				|| k.runs != none || k.made != none))
			|| (k.implements_name != '' && (!make_kind_name(k.implements_name) || k.version < 1 || k.fingerprint == '')) {
			return error('invalid/makeCatalog')
		}
		if hook := k.pending {
			if k.made != none || !directory_name(hook.failure) {
				return error('invalid/makeCatalog')
			}
		}
		if run := k.runs { run_url(run.own_url)! }
		mut schema := thing_args(k.input_schema)!
		if str_field(schema, 'type') != 'object' { return error('invalid/makeCatalog') }
		full := durable.request_schema(json2.Any(schema))!
		schema.delete('required')
		partial := durable.request_schema(json2.Any(schema))!
		entries[k.name] = MakeEntry{0, k, full, partial, rank}
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut settings := d.settings
	now := if policy_locks_key in settings.cache { d.config.clock()! } else { i64(0) }
	version := settings.make_catalog.generation + 1
	mut installed := if patch {
		settings.make_catalog.kinds.clone()
	} else {
		map[string]MakeEntry{}
	}
	for name, entry in entries {
		if entry.kind.people && name in settings.jobs.spaces { return error('invalid/makeCatalog') }
		installed[name] = MakeEntry{ ...entry, registration: version }
	}
	if installed.len > 512 { return error('invalid/makeCatalog') }
	if patch { faces = settings.make_catalog.faces.clone() }
	settings.make_catalog = MakeCatalog{version, installed, faces}
	d.refresh_locks(false, now)
	mut pulse := d.host.policies
	pulse.signal()
	d.activate_sweeps(kinds.any(it.workspace_gone != none))
	d.notify_workspace_catalog()
	settings.jobs.signal()
	settings.generation++
}

// The board fixture can be uninstalled without removing existing items.
// Keep the original registrations for restoration and cleanup.
fn (d &PeopleDirectory) available_makers() MakeCatalog {
	catalog := d.settings.make_catalog
	if !d.settings.boards_absent || ('test.board' !in catalog.kinds && 'test.guard' !in catalog.kinds) {
		return catalog
	}
	mut kinds := catalog.kinds.clone()
	kinds.delete('test.board')
	kinds.delete('test.guard')
	return MakeCatalog{ ...catalog, kinds: kinds }
}

fn make_category(input map[string]json2.Any) int {
	return ['', 'kind', 'interface'].index(str_field(input, 'category'))
}

fn (catalog MakeCatalog) accepts(target map[string]json2.Any, name string) bool {
	category := make_category(target)
	wanted := str_field(target, 'kind')
	entry := catalog.kinds[name] or { return false }
	k := entry.kind
	mut compatible := false
	if history := catalog.faces[wanted] {
		compatible = contracts.make_request_interface(wanted == k.implements_name, k.version in history,
			history[k.version] == k.fingerprint)
	}
	return contracts.make_request_match(category, true, wanted == name, wanted in catalog.faces, compatible)
}

fn (v &PeopleView) make_permits(target map[string]json2.Any, rank int) bool {
	catalog := v.make_catalog
	for name, item in catalog.kinds {
		if rank >= item.minimum && v.make_limit(name).code == 0 && catalog.accepts(target, name) {
			return true
		}
	}
	return false
}

fn (catalog MakeCatalog) target(input json2.Any) !json2.Any {
	if input !is map[string]json2.Any { return error('invalid/requestInputInvalid') }
	mut args := input.as_map().clone()
	name := str_field(args, 'kind')
	if !make_kind_name(name) || args.len != 1 + int('prefill' in args) {
		return error('invalid/requestInputInvalid')
	}
	category := contracts.make_request_category(name in catalog.kinds, name in catalog.faces)
	if category == 0 { return error('invalid/makeTarget') }
	if suggest := args['prefill'] {
		values := suggest.as_map()
		shape := valid_make_prefill(suggest)
		mut valid := false
		if entry := catalog.kinds[name] {
			if 'input' in values {
				entry.partial.validate('input', field(values, 'input')) or { return error('invalid/makePrefill') }
				valid = true
			}
		}
		if !contracts.make_request_suggestion(category, shape, 'input' in values, valid) {
			return error('invalid/makePrefill')
		}
	}
	args['category'] = ['', 'kind', 'interface'][category]
	return json2.Any(args)
}

fn valid_make_prefill(raw json2.Any) bool {
	if raw !is map[string]json2.Any { return false }
	values := raw.as_map()
	return values.keys().all(it in ['name', 'input']) && ('name' !in values || directory_name(str_field(values, 'name')))
		&& ('input' !in values || field(values, 'input') is map[string]json2.Any)
}

fn (v &PeopleView) may_answer(row map[string]json2.Any, rank int, member bool) bool {
	return contracts.make_request_respond(member, v.make_permits(field(row, 'input').as_map(), rank))
}
