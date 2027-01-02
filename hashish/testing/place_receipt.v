module testing

import hashish.internal.contracts
import hashish.internal.model { digest, str_field, valid_digest }
import json2

const place_receipt_prefix = 'placeReceipt/'

struct PlaceReceipt {
	key       string
	signature string
	id        string
}

fn validate_place_receipt(key string, row map[string]json2.Any) ! {
	if !valid_digest(key.all_after('/')) || row.len != 2 || !valid_digest(str_field(row, 'signature'))
		|| !directory_id(str_field(row, 'workspace')) {
		return error(unavailable)
	}
}

// Run only after the holder, effective grant and private-parent check.
// Retain a tombstone for removed workspaces so a retry never recreates one.
fn (v &PeopleView) place_receipt(intent WorkspaceIntent, receipt string, args map[string]json2.Any) !PlaceReceipt {
	if receipt == '' { return PlaceReceipt{} }
	if intent.actor.kind != 'worker' || intent.method != 'makeWorkspace' || intent.kind != 'pi.test-places.place'
		|| !thing_text(receipt) {
		return error(unavailable)
	}
	key := place_receipt_prefix + digest(json2.Any([json2.Any(intent.actor.id), json2.Any(receipt)]))
	signature := digest(json2.Any([json2.Any(intent.at), json2.Any(args)]))
	old := if key in v.docs { v.row(key)! } else { map[string]json2.Any{} }
	id := str_field(old, 'workspace')
	current := v.workspace_reader(intent.actor, intent.at)!
	allowed := current.rank >= 3 && contracts.creation_private(true, intent.closed, current.rank)
	count := v.docs.keys().filter(it.starts_with(place_receipt_prefix)).len
	action := contracts.fixture_make_place(v.live_place(intent.at), allowed, str_field(args, 'name').runes().len,
		key in v.docs, str_field(old, 'signature') == signature, count)
	if action == 0 { return error(unavailable) }
	if action == 1 {
		if !v.live_place(id) || v.parent_of(id) != intent.at || v.row_kind(id) != intent.kind
			|| ('private/' + id in v.docs) != intent.closed {
			return error(unavailable)
		}
		v.workspace_reader(intent.actor, id)!
		return PlaceReceipt{key, signature, id}
	}
	return PlaceReceipt{key, signature, ''}
}

fn (mut v PeopleView) remember_place(pending PlaceReceipt, result json2.Any) ! {
	if pending.key == '' { return }
	if pending.key in v.docs || result !is string { return error(unavailable) }
	v.docs[pending.key] = json2.Any({
		'workspace': json2.Any(result.str())
		'signature': json2.Any(pending.signature)
	})
}
