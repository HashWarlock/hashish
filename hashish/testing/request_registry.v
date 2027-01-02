module testing

import context
import hashish.internal.model { encode, field, sorted_keys, str_field, valid_digest }
import json2

const request_form_prefix = 'requestForm/'

fn validate_form_record(key string, row map[string]json2.Any) ! {
	name := str_field(row, 'type')
	parts := str_field(row, 'fingerprint').split(':')
	if row.len != 4 || key != request_form_prefix + name || !name.contains('.') || name.len > 256
		|| name.starts_with('pi.things.') || 'version' !in row || form_version(row) < 1
		|| parts.len != 2 || parts.any(it.len != 16 || !it.bytes().all(it.is_hex_digit()))
		|| !valid_digest(str_field(row, 'digest')) {
		return error(unavailable)
	}
}

// A missing plugin does not erase the previous acceptance decision.
// Refusing a proposal retains the record and deactivates the runtime
// binding until the plugin supplies a compatible declaration.
fn (mut v PeopleView) record_declarations(proposals map[string]RequestForm) ![]string {
	mut refused := []string{}
	for name in sorted_keys(proposals.keys()) {
		form := proposals[name] or { return error(unavailable) }
		decl := define_request(name.all_before_last('.'), name.all_after_last('.'), form)!
		key := request_form_prefix + name
		old := if key in v.docs { v.row(key)! } else { map[string]json2.Any{} }
		action := form_action(old, decl)
		if action == 0 {
			refused << name
			v.declarations.delete(name)
			continue
		}
		if action == 2 {
			v.docs[key] = json2.Any({
				'type':        json2.Any(name)
				'version':     form.version
				'fingerprint': decl.fingerprint
				'digest':      decl.digest
			})
		}
		v.declarations[name] = decl
	}
	if v.declarations.len > 128 || v.docs.keys().filter(it.starts_with(request_form_prefix)).len > 1024 {
		return error(unavailable)
	}
	return refused
}

fn (v &PeopleView) accepted_form(name string) !RequestDeclaration {
	decl := v.declarations[name] or { return error('invalid/requestTypeUnavailable') }
	old := v.row(request_form_prefix + name) or { return error('invalid/requestTypeUnavailable') }
	if form_action(old, decl) != 1 { return error('invalid/requestTypeUnavailable') }
	return decl
}

// Trusted plugin setup only. Replace this plugin's live entries as one
// turn. Entries are short names, never a cross-plugin selector.
pub fn (t TestThings) serve_request_types(plugin string, forms map[string]RequestForm, ctx context.Context) ![]string {
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.live() || !host.tree.intact() || thing_cancelled(ctx)
		|| forms.len > 128 {
		return error(unavailable)
	}
	mut proposals := map[string]RequestForm{}
	for short, form in forms {
		decl := define_request(plugin, short, form)!
		proposals[decl.name] = form
	}
	mut v := d.load(false)!
	for name in v.declarations.keys() {
		if name.all_before_last('.') == plugin { v.declarations.delete(name) }
	}
	refused := v.record_declarations(proposals)!
	v.validate()!
	d.publish(v, ctx)!
	mut settings := d.settings
	settings.declarations = v.declarations.clone()
	return refused
}

pub fn (t TestThings) registered_request(name string, ctx context.Context) !RequestDeclaration {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := d.question_snapshot()!
	return v.accepted_form(name)!
}

// Public projection of the durable form. Exclude local digest and hooks.
pub fn (t TestThings) recorded_request(name string, ctx context.Context) !string {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := d.question_snapshot()!
	row := v.row(request_form_prefix + name) or { return 'null' }
	return encode({
		'type':        field(row, 'type')
		'version':     field(row, 'version')
		'fingerprint': field(row, 'fingerprint')
	})
}
