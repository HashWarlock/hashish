module discussion

import hashish.internal.contracts
import hashish.internal.model { Graph, str_field, valid_digest, valid_principal }
import hashish.internal.schema { catalog_blank }
import hashish.internal.security { outcome_matches }
import hashish.internal.sqlite
import hashish.internal.storage { connect_sqlite, local, write_new }
import json2
import os
import rand
import time

// Discussion is durable product history. The disposable catalog and text
// index never contain conversation bodies.
pub const database = '.hashstack/discussion.sqlite'
const pragmas = 'PRAGMA trusted_schema = OFF; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;'
const discussion_schema = "
CREATE TABLE IF NOT EXISTS comments (
  seq INTEGER PRIMARY KEY, product TEXT NOT NULL, id TEXT NOT NULL,
  target TEXT NOT NULL, revision TEXT NOT NULL, parent TEXT NOT NULL,
  message TEXT NOT NULL, actor TEXT NOT NULL, at TEXT NOT NULL,
  UNIQUE(product, id)
);
CREATE INDEX IF NOT EXISTS comments_by_product ON comments(product, seq);
CREATE TABLE IF NOT EXISTS reviews (
  product TEXT NOT NULL, id TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('accepted','rejected')),
  actor TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(product, id),
  FOREIGN KEY(product, id) REFERENCES comments(product, id)
);"

fn db_path(root string) !string {
	path := local(root, database)!
	$if !windows {
		dir := os.dir(path)
		if os.exists(dir) && os.lstat(dir)!.mode & 0o022 != 0 {
			return error('Discussion directory writable by other users')
		}
	}
	for suffix in ['', '-journal', '-wal', '-shm'] {
		file := local(root, database + suffix)!
		info := os.lstat(file) or {
			if os.is_not_exist(err) { continue }
			return err
		}
		if info.get_filetype() != .regular || info.nlink > 1 {
			return error('Unsafe discussion file')
		}
	}
	return path
}

fn principal(actor string) !string {
	agent, user := actor.split_once('@') or { return error('Expected signed-in discussion actor') }
	if agent.len !in 1 .. 65 || agent[0] < `a` || agent[0] > `z`
		|| !agent.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`-`, `_`, `.`])
		|| !valid_principal(user) {
		return error('Invalid discussion actor')
	}
	return user
}

fn uuid(id string) bool {
	if id.len != 36 { return false }
	for i, c in id {
		if i in [8, 13, 18, 23] {
			if c != `-` { return false }
		} else if !c.is_digit() && (c < `a` || c > `f`) {
			return false
		}
	}
	return true
}

// The engine supplies its reviewed catalog graph, before adding any cases,
// security rulesets, discussion or request-specific evidence.
fn targets(product string, catalog Graph) !map[string]string {
	mut hashes := map[string]string{}
	for node in catalog.nodes {
		if node.kind in ['case', 'memory', 'comment'] { continue }
		if node.id in hashes || (node.kind == 'product' && node.id != 'product:' + product) {
			return error('Ambiguous discussion catalog')
		}
		hashes[node.id] = node.hash
	}
	if catalog_blank(product) || 'product:' + product !in hashes {
		return error('Mismatched discussion catalog')
	}
	return hashes
}

fn safe_message(text string) bool {
	return text.len <= 4096 && !catalog_blank(text)
		&& !text.bytes().any(it == 127 || (it < 32 && it !in [`\n`, `\r`, `\t`]))
		&& outcome_matches('noCredentials', json2.Any(json2.null), text)
}

struct Comment {
	id       string
	target   string
	revision string
	parent   string
	message  string
}

fn submission(args map[string]json2.Any, hashes map[string]string) !Comment {
	if args.keys().any(it !in ['id', 'target', 'hash', 'replyTo', 'message']) {
		return error('Unknown comment field')
	}
	id := if 'id' in args { str_field(args, 'id') } else { rand.uuid_v4() }
	target := str_field(args, 'target')
	revision := str_field(args, 'hash')
	parent := str_field(args, 'replyTo')
	text := str_field(args, 'message')
	if !uuid(id) || ('replyTo' in args && !uuid(parent)) || parent == id {
		return error('Invalid comment or reply ID')
	}
	current := valid_digest(revision) && target in hashes && hashes[target] == revision
	if !contracts.comment_allowed(current, safe_message(text), text.len) {
		if !current { return error('Unknown or stale catalog target') }
		return error('Expected a nonblank comment up to 4096 bytes without credentials')
	}
	return Comment{id, target, revision, parent, text}
}

fn add_comment(db &sqlite.Connection, product string, actor string, at string, entry Comment) ! {
	existing := db.query('SELECT target, revision, parent, message, actor FROM comments
		WHERE product = ? AND id = ?', [product, entry.id])!
	if existing.len != 0 {
		// A retried submit gets the original receipt without disclosing
		// the result of any subsequent review.
		if existing[0] == [entry.target, entry.revision, entry.parent, entry.message, actor] {
			return
		}
		return error('Comment ID already in use')
	}
	if entry.parent != '' {
		rows := db.query('SELECT target, revision, parent FROM comments WHERE product = ? AND id = ?',
			[product, entry.parent])!
		if rows.len != 1 || !contracts.reply_allowed(rows[0][0] == entry.target,
			rows[0][1] == entry.revision, rows[0][2] == '') {
			return error('Expected a top-level comment on the same catalog revision')
		}
	}
	stmt := db.prepare('INSERT INTO comments (product,id,target,revision,parent,message,actor,at)
		VALUES (?,?,?,?,?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([product, entry.id, entry.target, entry.revision, entry.parent, entry.message,
		actor, at], 'Comment was not recorded')!
}

fn add_review(db &sqlite.Connection, product string, actor string, at string, id string,
	verdict string, hashes map[string]string) !string {
	rows := db.query('SELECT c.actor, c.target, c.revision, COALESCE(r.status, ?) FROM comments c
		LEFT JOIN reviews r ON r.product = c.product AND r.id = c.id
		WHERE c.product = ? AND c.id = ?', ['pending', product, id])!
	if rows.len != 1 { return error('Unknown comment') }
	row := rows[0]
	current := valid_digest(row[2]) && hashes[row[1]] == row[2]
	independent := principal(row[0])! != principal(actor)!
	if !contracts.comment_review_allowed(verdict, current, row[3] == 'pending', independent) {
		if !independent { return error('A different signed-in user must review the comment') }
		if !current { return error('Stale comment target') }
		return error('Comment already reviewed')
	}
	status := if verdict == 'accept' { 'accepted' } else { 'rejected' }
	stmt := db.prepare('INSERT INTO reviews (product,id,status,actor,at) VALUES (?,?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([product, id, status, actor, at], 'Review was not recorded')!
	return status
}

// Authorization precedes this call. An immediate transaction serializes the
// duplicate check, thread/reviewer checks and insert across users.
pub fn append(root string, product string, actor string, tool string, args map[string]json2.Any,
	catalog Graph) !json2.Any {
	principal(actor)!
	hashes := targets(product, catalog)!
	verdict := str_field(args, 'verdict')
	mut entry := Comment{}
	if tool == 'map.comment' {
		entry = submission(args, hashes)!
	} else if tool == 'map.review' {
		id := str_field(args, 'id')
		if args.len != 2 || !uuid(id) || verdict !in ['accept', 'reject'] {
			return error('Expected a comment ID and an accept or reject verdict')
		}
		entry = Comment{ id: id }
	} else {
		return error('Unknown discussion tool')
	}
	path := db_path(root)!
	if (tool == 'map.review' || entry.parent != '') && !os.exists(path) {
		return error('Unknown comment')
	}
	os.mkdir_all(os.dir(path), mode: 0o700)!
	ignore := local(root, '.hashstack/.gitignore')!
	if !os.exists(ignore) {
		write_new(ignore, '*\n') or {
			if !os.is_file(ignore) { return err }
		}
	}
	mut db := connect_sqlite(path, storage.sqlite_read_write_create)!
	defer { db.close() }
	$if !windows {
		os.chmod(path, 0o600)!
	}
	db.exec(pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	db.exec(discussion_schema)!
	at := time.utc().format_ss_milli().replace(' ', 'T') + 'Z'
	mut status := 'pending'
	if tool == 'map.comment' {
		add_comment(db, product, actor, at, entry)!
	} else {
		status = add_review(db, product, actor, at, entry.id, verdict, hashes)!
	}
	db.commit()!
	return {
		'id':     json2.Any(entry.id)
		'status': status
	}
}
