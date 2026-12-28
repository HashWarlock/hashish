module roomsearch

import hashish.internal.model { encode }
import json2
import rand

pub struct HistoryHit {
pub:
	entry   i64
	role    string
	snippet string
}

pub struct HistoryMatches {
pub:
	hits            []HistoryHit
	more            bool
	indexed_through i64
}

const session_join = ' FROM message_search JOIN messages m ON m.rowid=message_search.rowid
	WHERE message_search MATCH ? AND NOT EXISTS (SELECT 1 FROM deleted_sessions WHERE session=m.session)'

fn (index HistoryIndex) history(key HistoryKey, query string, before i64, limit int) !(Bookmark, HistoryMatches) {
	mut db := index.connect(false, false)!
	defer { db.close() }
	cursor := index.bookmark(db, key)!
	expr := history_match(query)
	if expr == '' || cursor.removed {
		return cursor, HistoryMatches{ indexed_through: cursor.through }
	}
	bound := if before == 0 { i64(9007199254740991) } else { before }
	rows := db.query("SELECT m.entry,m.role,substr(snippet(message_search,0,'','','…',24),1,300)" +
		session_join + ' AND m.session=? AND m.room=? AND m.entry<? ORDER BY rank,m.entry DESC LIMIT ?',
		[expr, key.session, key.room.str(), bound.str(), (limit + 1).str()])!
	mut hits := []HistoryHit{}
	for row in rows[..int_min(limit, rows.len)] {
		hits << HistoryHit{row[0].i64(), row[1], row[2]}
	}
	return cursor, HistoryMatches{hits, rows.len > limit, cursor.through}
}

pub fn (worker HistoryWorker) search(query string, before i64, limit int) !HistoryMatches {
	if before < 0 || before > 9007199254740991 { return error(search_error) }
	validate(query, true, 0, limit) or { return error(search_error) }
	mut s := worker.server.state
	s.enter()!
	defer { s.leave() }
	w := s.binding(worker.token) or {
		s.detach(worker.token)
		return error(search_error)
	}
	cursor, result := s.index.history(w.key, query, before, limit) or {
		s.stop()
		return error(search_error)
	}
	s.binding(worker.token) or {
		s.detach(worker.token)
		return error(search_error)
	}
	current := s.index.lookup(w.key) or {
		s.stop()
		return error(search_error)
	}
	if cursor.removed || current.removed || cursor.generation != current.generation {
		s.detach(worker.token)
		return error(search_error)
	}
	return result
}

struct EntryTarget {
	session string
	room    i64
	entry   i64
	ticket  string
}

struct Candidate {
	target  EntryTarget
	speaker string
	at      i64
	snippet string
}

fn (index HistoryIndex) matching(expr string) ![]string {
	if expr == '' { return []string{} }
	mut db := index.connect(false, false)!
	defer { db.close() }
	rows := db.query('SELECT DISTINCT m.session' + session_join + ' ORDER BY m.session', [expr])!
	return rows.map(it[0])
}

fn (index HistoryIndex) visible(expr string, sessions []string, limit int) ![]Candidate {
	mut db := index.connect(false, false)!
	defer { db.close() }
	marker := rand.uuid_v4()
	rows := db.query("SELECT m.session,m.room,m.entry,m.ticket,m.role,m.at,
		snippet(message_search,0,?,'','…',24)" + session_join +
		' AND m.session IN (SELECT value FROM json_each(?))
		ORDER BY rank,m.at DESC,m.session,m.entry DESC LIMIT ?',
		[marker, expr, encode(sessions.map(json2.Any(it))), limit.str()])!
	mut result := []Candidate{cap: rows.len}
	for row in rows {
		target := EntryTarget{row[0], row[1].i64(), row[2].i64(), row[3]}
		result << Candidate{target, row[4], row[5].i64(), clip(row[6], marker)}
	}
	return result
}

// Verify the exact indexed entry after authorization callbacks. A purge,
// repair or replacement can occur on a different client during the call.
fn (index HistoryIndex) present(targets []EntryTarget) !bool {
	mut db := index.connect(false, false)!
	defer { db.close() }
	for target in targets {
		if db.query('SELECT 1 FROM messages m JOIN message_search f ON f.rowid=m.rowid
			WHERE m.session=? AND m.room=? AND m.entry=? AND m.ticket=?
			AND NOT EXISTS (SELECT 1 FROM deleted_sessions WHERE session=m.session)',
			[target.session, target.room.str(), target.entry.str(), target.ticket])!.len != 1 {
			return false
		}
	}
	return true
}
