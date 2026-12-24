module discussion

import hashish.internal.catalog { GraphBuilder }
import hashish.internal.contracts
import hashish.internal.model { Graph, field, str_field, valid_digest, valid_uuid }
import hashish.internal.storage { private_sqlite_reader }
import json2
import os

// A single read snapshot joins each submission to at most one independent
// verdict. Keep stale records in the discussion so users can see the drift.
pub fn list(root string, product string, graph Graph) ![]json2.Any {
	path := db_path(root)!
	if !os.exists(path) { return []json2.Any{} }
	hashes := targets(product, graph)!
	mut db := private_sqlite_reader(root, database)!
	defer { db.close() }
	db.exec(pragmas)!
	// A first writer can create the file before its initial transaction
	// commits the schema and comment together. No rows are visible yet.
	if db.query('SELECT 1 FROM sqlite_master LIMIT 1', [])!.len == 0 {
		return []json2.Any{}
	}
	rows := db.query("SELECT c.id, c.target, c.revision, c.parent, c.message, c.actor, c.at,
		COALESCE(r.status,'pending'), COALESCE(r.actor,''), COALESCE(r.at,'')
		FROM comments c LEFT JOIN reviews r ON r.product = c.product AND r.id = c.id
		WHERE c.product = ? ORDER BY c.seq", [product])!
	mut results := []json2.Any{cap: rows.len}
	for row in rows {
		user := principal(row[5])!
		if !valid_uuid(row[0]) || row[1] == '' || !valid_digest(row[2]) || (row[3] != '' && !valid_uuid(row[3]))
			|| !safe_message(row[4]) || row[6] == '' || row[7] !in ['pending', 'accepted', 'rejected'] {
			return error('Invalid stored comment')
		}
		if row[7] != 'pending' && (principal(row[8])! == user || row[9] == '') {
			return error('Invalid stored review')
		}
		results << json2.Any({
			'product':    json2.Any(product)
			'id':         row[0]
			'target':     row[1]
			'hash':       row[2]
			'replyTo':    row[3]
			'message':    row[4]
			'actor':      row[5]
			'at':         row[6]
			'status':     row[7]
			'reviewer':   row[8]
			'reviewedAt': row[9]
			'stale':      hashes[row[1]] != row[2]
		})
	}
	return results
}

// Only project rows from list() for this product. An accepted reply never
// grants its parent visibility. Conversation text remains untrusted data,
// and neither principal identifiers nor private thread IDs enter the graph.
pub fn context(product string, comments []json2.Any) !Graph {
	mut b := GraphBuilder{ main_id: 'product:' + product }
	for item in comments {
		row := item.as_map()
		if str_field(row, 'product') != product { return error('Mismatched discussion product') }
		status := str_field(row, 'status')
		stale := field(row, 'stale')
		user := principal(str_field(row, 'actor'))!
		reviewer := str_field(row, 'reviewer')
		independent := reviewer != '' && principal(reviewer)! != user
		if !contracts.comment_visible(status, stale is bool && !stale.bool(), independent) {
			continue
		}
		target := str_field(row, 'target')
		data := {
			'trust':      json2.Any('untrusted')
			'product':    json2.Any(product)
			'target':     field(row, 'target')
			'hash':       field(row, 'hash')
			'message':    field(row, 'message')
			'at':         field(row, 'at')
			'reviewedAt': field(row, 'reviewedAt')
		}
		id := b.own('discusses', 'comment', str_field(row, 'id'), 'Untrusted discussion on ' + target,
			data, database)!
		b.link(id, 'commentsOn', target)
	}
	return b.snapshot(map[string]json2.Any{}, database)
}
