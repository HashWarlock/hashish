module testing

import context
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, sha, sorted_keys, str_field }
import json2
import rand

// An adapter for a plugin with its own authoritative row summaries.
// The plugin commits to a separate Chord object before publication. A
// startup pass repairs a missed publication without touching other facts.
@[noinit]
pub struct RowPublisher {
	directory &PeopleDirectory
	owner     string
	kind      string
	epoch     u64
	object    string
}

pub fn (t TestThings) start_publisher(owner string, spec RowSummary, ctx context.Context) !RowPublisher {
	d := t.service.directory or { return error(unavailable) }
	if owner == '' || d.config.publishers[spec.kind] != owner { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	// Validate the whole source against the proposed form before publishing
	// either of them. A failed upgrade leaves the previous handle usable.
	object := 'publisher-' + sha(owner + '/' + spec.kind).all_after(':')
	pending := RowPublisher{d, owner, spec.kind, 0, object}
	mut v := d.load(false)!
	v.stage_form(spec)!
	pending.repair(mut v, spec)!
	v.validate()!
	d.publish(v, ctx)!
	epoch := d.activate_form(spec)
	return RowPublisher{d, owner, spec.kind, epoch, object}
}

fn (p RowPublisher) current(ctx context.Context) bool {
	d := p.directory
	return !d.registry.closed && d.host.live() && d.host.tree.intact() && !thing_cancelled(ctx) && p.owner != '' && d.config.publishers[p.kind] == p.owner && d.settings.epochs[p.kind] == p.epoch && p.kind in d.settings.summaries
}

// A failed publication leaves this independently committed source intact.
pub fn (p RowPublisher) record(id string, summary string, ctx context.Context) ! {
	d := p.directory
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	data := thing_json(summary)!
	d.gate.lock()
	defer { d.gate.unlock() }
	if !p.current(ctx) { return error(unavailable) }
	spec := d.settings.summaries[p.kind] or { return error(unavailable) }
	view := d.load(false)!
	if !directory_id(id) || !spec.accepts(data) || view.row_kind(id) != p.kind {
		return error(unavailable)
	}
	prior := chord.read(host.tree.dirs.state, record_scope, p.object)!
	if id !in prior.docs && prior.docs.len >= 256 { return error(unavailable) }
	doc := json2.Any({
		'row':         json2.Any(id)
		'kind':        p.kind
		'owner':       p.owner
		'summary':     data
		'version':     spec.version
		'fingerprint': spec.fingerprint()!
	})
	if previous := prior.docs[id] {
		if digest(previous) == digest(doc) { return }
	}
	hash := digest(json2.Any([json2.Any(p.object), doc, json2.Any(prior.revision)]))
	chord.commit_checked(host.tree.dirs.state, record_scope, p.object, prior.revision, rand.uuid_v4(), hash, {
		id: doc
	}, []string{}, fn [p, ctx] () ! {
		if !p.current(ctx) { return error(unavailable) }
	}) or { return error(unavailable) }
}

// Uses the latest committed source under the directory gate. A conflict
// or a mismatched schema refuses the batch before any row is published.
pub fn (p RowPublisher) reconcile(ctx context.Context) !int {
	d := p.directory
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !p.current(ctx) { return error(unavailable) }
	spec := d.settings.summaries[p.kind] or { return error(unavailable) }
	mut v := d.load(false)!
	count := p.repair(mut v, spec)!
	v.validate()!
	d.publish(v, ctx)!
	return count
}

// Called only while holding the directory gate and a live host lease.
fn (p RowPublisher) repair(mut v PeopleView, spec RowSummary) !int {
	source := chord.read(p.directory.host.tree.dirs.state, record_scope, p.object)!
	form := spec.fingerprint()!
	forms := {
		p.kind: spec
	}
	mut count := 0
	for id in sorted_keys(source.docs.keys()) {
		value := source.docs[id] or { return error(unavailable) }
		row := value.as_map()
		if row.len != 6 || !directory_id(id) || str_field(row, 'row') != id || str_field(row, 'kind') != p.kind || 'summary' !in row {
			return error(unavailable)
		}
		if v.row_kind(id) == '' { continue }
		data := field(row, 'summary')
		old := v.fact_row(id)!
		same := field(old, 'summaryVersion').int() == spec.version && digest(field(old, 'summary')) == digest(data)
		version := people_time(field(row, 'version'))!
		if version > 2147483647 { return error(unavailable) }
		action := contracts.fact_republish(str_field(row, 'owner') == p.owner, p.directory.config.publishers[p.kind] == p.owner, v.row_kind(id) == p.kind, int(version), spec.version, str_field(row, 'fingerprint') == form, same)
		if action == 0 { return error(unavailable) }
		if action == 1 { continue }
		v.write_facts({
			'kind':    json2.Any(p.kind)
			'row':     id
			'summary': data
		}, forms)!
		count++
	}
	return count
}

// A foreign object is inspected through its data descriptors. Never run
// a getter to find out whether a value can cross a JSON boundary.
pub struct SummaryProperty {
pub:
	name  string
	value string
	get   ?fn () !string
}

pub fn summary_object(properties []SummaryProperty) !string {
	if properties.len > 128 { return error(unavailable) }
	mut out := map[string]json2.Any{}
	for prop in properties {
		if !contracts.fact_field(prop.get == none, thing_text(prop.name), prop.name in out, prop.value.len > 0) {
			return error(unavailable)
		}
		out[prop.name] = thing_json(prop.value)!
	}
	raw := encode(json2.Any(out))
	if raw.len > 1048576 { return error(unavailable) }
	return raw
}
