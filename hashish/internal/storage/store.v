module storage

import hashish.internal.contracts
import hashish.internal.model { Graph, encode, parse_json }
import hashish.internal.sqlite
import json2
import strings

const index_schema = '
PRAGMA foreign_keys = ON;
BEGIN;
CREATE TABLE metadata (digest TEXT NOT NULL);
CREATE TABLE nodes (
  rowid INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL, kind TEXT NOT NULL,
  title TEXT NOT NULL, hash TEXT NOT NULL, source TEXT NOT NULL, data TEXT NOT NULL
);
CREATE INDEX by_hash ON nodes(hash);
CREATE VIRTUAL TABLE terms USING fts5(id, title, kind, body);
CREATE TABLE edges (
  src TEXT NOT NULL REFERENCES nodes(id), relation TEXT NOT NULL,
  dst TEXT NOT NULL REFERENCES nodes(id), PRIMARY KEY(src, relation, dst)
);
CREATE INDEX incoming ON edges(dst);
'

// Keep data intact in nodes. The flattened text is only for ranking and snippets.
pub fn index_body(value json2.Any) string {
	match value {
		json2.Null { return '' }
		[]json2.Any { return value.map(index_body(it)).join(' ') }
		map[string]json2.Any {
			mut parts := []string{cap: value.len}
			for key, item in value {
				if key == 'content' {
					parts << index_body(item)
					continue
				}
				mut label := strings.new_builder(key.len)
				for i, c in key {
					if i > 0 && key[i - 1] >= `a` && key[i - 1] <= `z` && c.is_capital() {
						label.write_u8(` `)
					}
					label.write_u8(c)
				}
				parts << label.str() + ': ' + index_body(item)
			}
			return parts.join(' ')
		}
		else { return value.str() }
	}
}

pub fn write_index(path string, graph Graph) ! {
	mut db := connect_sqlite(path, sqlite_read_write_create)!
	// Closing rolls back the entire transaction on any failed insert.
	defer { db.close() }
	db.exec(index_schema)!
	meta := db.prepare('INSERT INTO metadata VALUES (?)')!
	defer { meta.close() }
	meta.insert_one([graph.digest], 'Index metadata was not recorded')!
	node := db.prepare('INSERT INTO nodes (rowid, id, kind, title, hash, source, data)
		VALUES (?, ?, ?, ?, ?, ?, ?)')!
	defer { node.close() }
	terms := db.prepare('INSERT INTO terms (rowid, id, title, kind, body) VALUES (?, ?, ?, ?, ?)')!
	defer { terms.close() }
	for i, n in graph.nodes {
		rowid := (i + 1).str()
		node.insert_one([rowid, n.id, n.kind, n.title, n.hash, n.source, encode(n.data)],
			'Index node was not recorded')!
		terms.insert_one([rowid, n.id, n.title, n.kind, index_body(n.data)],
			'Index term was not recorded')!
	}
	edge := db.prepare('INSERT INTO edges VALUES (?, ?, ?)')!
	defer { edge.close() }
	for e in graph.edges {
		edge.insert_one([e.from, e.relation, e.to], 'Index edge was not recorded')!
	}
	db.commit()!
}

// Index is an open, read-only snapshot. Reopen it after sync.
pub struct Index {
	db &sqlite.Connection
pub:
	digest string
}

pub fn read_index(path string) !Index {
	mut db := $if windows {
		detached_snapshot(path)!
	} $else {
		connect_sqlite(path, sqlite_read_only)!
	}
	mut opened := false
	defer {
		if !opened {
			db.close()
		}
	}
	db.exec('PRAGMA trusted_schema = OFF')!
	rows := db.query('SELECT digest FROM metadata LIMIT 2', [])!
	if rows.len != 1 {
		return error('Invalid memory index. Run hashish sync.')
	}
	opened = true
	return Index{ db: db, digest: rows[0][0] }
}

// close releases the snapshot. Copies of the handle share the connection.
pub fn (idx Index) close() {
	mut db := idx.db
	db.close()
}

const index_labels = 'n.id, n.kind, n.title, n.hash, n.source'
const index_summary = index_labels + ', substr(terms.body, 1, 180) AS snippet'
const index_tables = 'nodes n JOIN terms ON terms.rowid = n.rowid'

// A separate exact-ID query avoids making SQLite scan the whole hash index.
fn index_selector(id string) (string, []string, bool) {
	hex := id.to_lower().trim_string_left('sha256:')
	if hex.len >= 8 && hex.len <= 64 && hex.bytes().all(it.is_hex_digit()) {
		return '(n.id = ? OR n.hash GLOB ?)', [id, 'sha256:' + hex + '*'], true
	}
	return 'n.id = ?', [id], false
}

fn index_node(row []string) map[string]json2.Any {
	return {
		'id':     json2.Any(row[0])
		'kind':   row[1]
		'title':  row[2]
		'hash':   row[3]
		'source': row[4]
	}
}

fn index_hit(row []string) json2.Any {
	mut hit := index_node(row)
	hit['snippet'] = row[5]
	return hit
}

// get retrieves a node by exact ID, full SHA-256 hash or unique prefix.
pub fn (idx Index) get(id string) !json2.Any {
	selector, mut args, _ := index_selector(id)
	args << id
	rows := idx.db.query('SELECT ${index_labels}, n.data FROM nodes n
		WHERE ${selector} ORDER BY n.id = ? DESC LIMIT 2', args)!
	found, ambiguous := contracts.index_lookup(rows.len, rows.len > 0 && rows[0][0] == id)
	if ambiguous {
		return error('Ambiguous hash. Specify a node ID.')
	}
	if !found {
		return json2.null
	}
	mut data := index_node(rows[0])
	data['data'] = parse_json(rows[0][5])!
	return data
}

// Each pair bounds a run of Unicode letters, numbers or combining marks.
// Count the boundaries at or below the code point. Odd means inside a run.
fn word_character(r rune) bool {
	if r < 128 { return u8(r).is_alnum() }
	mut lo := 0
	mut hi := word_boundaries.len
	for lo < hi {
		mid := (lo + hi) / 2
		if word_boundaries[mid] <= int(r) { lo = mid + 1 } else { hi = mid }
	}
	return lo % 2 != 0
}

// Only literal token prefixes reach FTS5. Never treat user text as syntax.
fn index_terms(query string) string {
	mut tokens := []string{}
	mut part := []rune{}
	for r in query.runes() {
		if word_character(r) {
			part << r
		} else if part.len > 0 {
			tokens << '"${part.string()}"*'
			part.clear()
		}
	}
	if part.len > 0 {
		tokens << '"${part.string()}"*'
	}
	return tokens.join(' AND ')
}

// search prioritizes exact matches before ranking prefix matches by BM25.
pub fn (idx Index) search(query string, kind string, limit int) !json2.Any {
	if contracts.index_remaining(limit, 0, false) < 0 {
		return error('limit must be an integer from 1 to 100')
	}
	text := query.trim_space()
	selector, mut args, by_hash := index_selector(text)
	args << [kind, kind, text, limit.str()]
	rows := idx.db.query("SELECT ${index_summary} FROM ${index_tables}
		WHERE ${selector} AND (? = '' OR n.kind = ?)
		ORDER BY n.id = ? DESC, n.id LIMIT ?", args)!
	mut hits := rows.map(index_hit(it))
	remaining := contracts.index_remaining(limit, hits.len, by_hash)
	if remaining < 0 {
		return error('Invalid memory index result count.')
	}
	if remaining == 0 {
		return hits
	}
	terms := index_terms(text)
	if terms != '' {
		matches := idx.db.query("SELECT ${index_labels}, snippet(terms, 3, '', '', ' … ', 28)
			FROM ${index_tables} WHERE terms MATCH ? AND n.id != ? AND (? = '' OR n.kind = ?)
			ORDER BY bm25(terms, 5, 8, 3, 1), n.id LIMIT ?",
			[terms, text, kind, kind, remaining.str()])!
		for row in matches {
			hits << index_hit(row)
		}
	}
	return hits
}

// neighbors follows incoming and outgoing graph edges in stable order.
pub fn (idx Index) neighbors(id string) !json2.Any {
	current := idx.get(id)!
	mut links := []json2.Any{}
	if current is json2.Null {
		return links
	}
	key := current.as_map()['id']!.str()
	rows := idx.db.query("SELECT ${index_summary}, relation, direction FROM ${index_tables} JOIN (
		SELECT relation, 'out' AS direction, dst AS peer FROM edges WHERE src = ?
		UNION ALL
		SELECT relation, 'in' AS direction, src AS peer FROM edges WHERE dst = ?
	) ON n.id = peer ORDER BY direction, relation, n.id", [key, key])!
	for row in rows {
		links << json2.Any({
			'relation':  json2.Any(row[6])
			'direction': row[7]
			'node':      index_hit(row)
		})
	}
	return links
}
