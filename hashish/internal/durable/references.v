module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_digest }
import json2

// Resolve one immutable local entry. A fork's inherited entries keep their
// source ID. Never return task, lease, author or private meter documents.
pub fn reference_text(root string, product string, id string, kind string, revision int) !string {
	validate_scope(product)!
	validate_id(id)!
	if revision < 1 || kind !in ['summary', 'entry'] { return error('Invalid reference') }
	mut names := ['summary']
	if kind == 'entry' { names << 'entry-' + revision.str() }
	snapshot := chord.select_at(root, product, id, revision, names)!
	summary := checked_summary(snapshot, product)!
	if kind == 'summary' { return str_field(summary, 'title') }
	entry := committed_entry(snapshot.docs, revision)!
	if !contracts.vroom_message(str_field(entry, 'action'), 'message' in entry, false,
		number(field(summary, 'resetRevision'))!, revision) {
		return error('Reference must select a message')
	}
	return str_field(entry, 'message')
}

// Never confuse a stale catalog digest with the current product record.
// Unpinning removes reference access to that record even for an old recipe.
pub struct ReferencePins {
	product string
	pins    map[string]string
}

pub fn reference_pins(root string, product string, id string) !ReferencePins {
	validate_scope(product)!
	validate_id(id)!
	snapshot := chord.select_docs(root, product, id, ['summary', 'pins'])!
	summary := checked_summary(snapshot, product)!
	rows := field(snapshot.docs, 'pins')
	if rows !is []json2.Any || rows.as_array().len != number(field(summary, 'pinCount'))! {
		return error('Inconsistent Vroom pin count')
	}
	mut pins := map[string]string{}
	for pin in rows.as_array() {
		key := str_field(pin.as_map(), 'target')
		hash := str_field(pin.as_map(), 'hash')
		if key == '' || key in pins || !valid_digest(hash) {
			return error('Inconsistent Vroom pins')
		}
		pins[key] = hash
	}
	return ReferencePins{product, pins}
}

pub fn (p ReferencePins) allows(target string, hash string) bool {
	return contracts.vroom_anchor(true, p.pins[target] == hash, target == 'product:' + p.product, target in p.pins)
}

pub fn current_revision(root string, product string, id string) !int {
	validate_scope(product)!
	validate_id(id)!
	snapshot := chord.select_docs(root, product, id, ['summary'])!
	checked_summary(snapshot, product)!
	return snapshot.revision
}
