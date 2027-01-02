module chord

// A private writer can publish the physical pieces of one large Durable
// packet together. Every revision retains the normal document and byte
// bounds. The owner reconciles ambiguous commits by reopening the store.
// No caller-provided revision, name or receipt survives this boundary.
import hashish.internal.contracts
import hashish.internal.model { sha }
import json2

pub fn commit_fragments(root string, scope string, id string, expected int,
	parts []json2.Any, guard fn () !) !int {
	address(scope, id)!
	if contracts.store_group_head(expected, expected, parts.len) < 0 {
		return error('Invalid Chord fragment series')
	}
	mut db := begin_write(root)!
	defer { db.close() }
	head := contracts.store_group_head(expected, latest(db, scope, id)!, parts.len)
	if head < 0 { return error('Revision conflict') }
	ensure_generations(db)!
	for i, part in parts {
		// Use the same owned bytes for the fingerprint and the record.
		docs, size := batch({'batch': part}, [])!
		rev := expected + i + 1
		append_revision(db, scope, id, rev, rev.str(), sha(docs[0].body), docs, size)!
	}
	guard()!
	db.commit()!
	return head
}
