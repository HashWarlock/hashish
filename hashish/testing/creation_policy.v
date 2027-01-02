module testing

import context
import hashish.internal.model { field, registry_entries, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

// Compiled policy for interactive creation. Server setup is a separate
// capability. An empty layer means that restriction is absent.
pub struct MakeRestriction {
pub:
	kind    string
	invalid string
	blocked string
	listed  string
	gate    string
	locked  string
}

const make_limits_key = 'makePolicy'

fn validate_make_limits(row map[string]json2.Any) ! {
	if row.len !in 1 .. 513 { return error(unavailable) }
	for name, raw in row {
		entry := raw.as_map()
		if !make_kind_name(name) || workspace_maker(name) || entry.len != 2
			|| str_field(entry, 'by') !in ['admin', 'organization', 'pi'] || str_field(entry, 'key') !in roomroles.creation_reasons[1..5] {
			return error(unavailable)
		}
	}
}

fn (v &PeopleView) make_limit(name string) roomroles.CreationLimit {
	limit := v.compiled_limit(name)
	if limit.code != 0 { return limit }
	if policy := v.locks[name] {
		if policy.active() { return roomroles.CreationLimit{4, policy.by} }
	}
	return limit
}

fn (v &PeopleView) compiled_limit(name string) roomroles.CreationLimit {
	doc := v.docs[make_limits_key] or { return roomroles.CreationLimit{} }
	entry := doc.as_map()[name] or { return roomroles.CreationLimit{} }
	row := entry.as_map()
	return roomroles.CreationLimit{roomroles.creation_reasons.index(str_field(row, 'key')), str_field(row, 'by')}
}

// Replace the effective rules atomically and return just the changed
// names. Existing readers and pending answers use the new Chord revision.
pub fn (t TestThings) bind_make_policy(rules []MakeRestriction, ctx context.Context) ![]string {
	if rules.len > 512 { return error('invalid/makePolicy') }
	mut next := map[string]json2.Any{}
	mut names := map[string]bool{}
	for rule in rules {
		if !make_kind_name(rule.kind) || workspace_maker(rule.kind) || rule.kind in names {
			return error('invalid/makePolicy')
		}
		names[rule.kind] = true
		p := roomroles.CreationPolicy{rule.invalid, rule.blocked, rule.listed, rule.gate, rule.locked}
		limit := p.effective()!
		if limit.code != 0 {
			next[rule.kind] = json2.Any({
				'key': json2.Any(roomroles.creation_reasons[limit.code])
				'by':  limit.by
			})
		}
	}
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || d.settings.request_restore != '' { return error(unavailable) }
	mut v := d.question_snapshot()!
	old := registry_entries(v.docs, make_limits_key)
	for name, _ in old { names[name] = true }
	mut changed := []string{}
	for name in sorted_keys(names.keys()) {
		if field(old, name) != field(next, name) { changed << name }
	}
	if changed.len == 0 { return changed }
	if next.len == 0 {
		v.docs.delete(make_limits_key)
	} else {
		v.docs[make_limits_key] = json2.Any(next)
	}
	v.advance_policy()!
	v.validate()!
	d.publish(v, ctx)!
	d.notify_workspace_catalog()
	return changed
}
