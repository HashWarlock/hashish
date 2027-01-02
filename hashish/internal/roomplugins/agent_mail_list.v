module roomplugins

// Pi agent-to-agent list.ts. See docs/vroom/PI-LICENSE.
import crypto.aes
import crypto.rand as secure
import encoding.hex
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.storage
import os

const mail_bad_cursor = 'agent-to-agent: invalid cursor'
const mail_passes = ['network', 'admin', 'replies']

pub struct MailSession {
pub:
	session string
	name    string
	may     string
	by      string
}

pub struct MailPage {
pub:
	sessions []MailSession
	next     string
}

struct MailCursor {
	pass  int
	after string
}

// A page may stop on a private or otherwise unreachable candidate. Keep
// its ID and even its length inside a fixed-size, broker-local envelope.
fn (m AgentMail) next_page(pass int, after string) !string {
	mut plain := []u8{len: 130}
	plain[0] = u8(pass)
	plain[1] = u8(after.len)
	for i, b in after { plain[i + 2] = b }
	cipher := aes.new_aes_gcm(m.cursor_key)!
	nonce := secure.bytes(aes.gcm_nonce_size)!
	mut token := nonce.clone()
	token << cipher.encrypt(plain, nonce, 'vroom-agent-mail-v1'.bytes())!
	return token.hex()
}

fn (m AgentMail) page_start(cursor string) !MailCursor {
	if cursor == '' { return MailCursor{1, ''} }
	if cursor.len != (aes.gcm_nonce_size + 130 + 16) * 2 { return error(mail_bad_cursor) }
	token := hex.decode(cursor) or { return error(mail_bad_cursor) }
	if token.hex() != cursor { return error(mail_bad_cursor) }
	cipher := aes.new_aes_gcm(m.cursor_key)!
	plain := cipher.decrypt(token[aes.gcm_nonce_size..], token[..aes.gcm_nonce_size],
		'vroom-agent-mail-v1'.bytes()) or { return error(mail_bad_cursor) }
	if plain.len != 130 || plain[0] < 1 || plain[0] > 3 || plain[1] > 128 {
		return error(mail_bad_cursor)
	}
	return MailCursor{int(plain[0]), plain[2..2 + int(plain[1])].bytestr()}
}

struct MailCandidate {
	pass int
	id   string
}

fn (m AgentMail) owed(after string, limit int) ![]string {
	if !os.exists(storage.private_sqlite_path(m.root, mail_file)!) { return []string{} }
	mut db := storage.private_sqlite_reader(m.root, mail_file)!
	defer { db.close() }
	if !mail_schema(db, false)! { return []string{} }
	rows := db.query(mail_owed_sql, [m.sender, after, limit.str()])!
	return rows.map(it[0])
}

// Consult the target's effective network even for entries supplied by an
// admin index. Its role or location could have changed since indexing.
fn (m AgentMail) directory_row(row MailCandidate, send bool, g MailGrant, inbox MailInbox,
	owed bool) ?MailSession {
	if !contracts.mail_caller(g.agent, g.active, g.approved, g.network == m.network, g.enabled)
		|| (g.target_network != '' && !mail_id(g.target_network))
		|| g.target_name.len > 4096 || g.target_name.contains('\x00') || !utf8.validate_str(g.target_name) {
		return none
	}
	choice := mail_choice(if send { 'send' } else { 'list' }, row.id == m.sender, g, inbox, owed)
	kind := contracts.mail_listing(row.pass, choice, m.network == g.target_network,
		inbox.inbox == 'open', g.admin, send)
	if kind == 0 { return none }
	if kind == 3 { return MailSession{row.id, g.target_name, 'reply', ''} }
	return MailSession{row.id, g.target_name, 'start', if kind == 1 { 'network' } else { 'admin' }}
}

// Fetch host facts outside the SQLite read transaction. Re-read all the
// mailbox facts together, including grants that could since have been spent.
fn (m AgentMail) listed(rows []MailCandidate, send bool) ![]MailSession {
	mut grants := []MailGrant{cap: rows.len}
	for row in rows {
		// A stored reply never confers permission to reveal a name.
		g := m.host.authorize(MailCheck{m.sender, row.id, 'list'})
		if row.pass == 3 {
			permission := m.require(row.id, 'send') or {
				grants << MailGrant{}
				continue
			}
			if permission.target_network != g.target_network
				|| permission.target_private != g.target_private || permission.admin != g.admin {
				grants << MailGrant{}
				continue
			}
		}
		grants << g
	}
	mut results := []MailSession{}
	if !os.exists(storage.private_sqlite_path(m.root, mail_file)!) {
		return m.unsaved(rows, grants, send)
	}
	mut db := storage.private_sqlite_reader(m.root, mail_file)!
	defer { db.close() }
	// A first write may have rolled back, leaving a valid empty file.
	if !mail_schema(db, false)! { return m.unsaved(rows, grants, send) }
	mail_current(db, m.sender, m.sender, false)!
	for i, row in rows {
		g := grants[i]
		if !g.target_live || !g.approved { continue }
		inbox := mail_current(db, m.sender, row.id, g.target_private)!
		owed := row.pass == 3 && send && db.query("SELECT 1 FROM mail WHERE target=? AND sender=?
			AND outcome='message' AND spent='' LIMIT 1", [m.sender, row.id])! == [['1']]
		entry := m.directory_row(row, send, g, inbox, owed) or { continue }
		results << entry
	}
	return results
}

fn (m AgentMail) unsaved(rows []MailCandidate, grants []MailGrant, send bool) []MailSession {
	mut results := []MailSession{}
	for i, row in rows {
		g := grants[i]
		entry := m.directory_row(row, send, g, mail_inbox('', false, g.target_private), false) or { continue }
		results << entry
	}
	return results
}

fn (m AgentMail) can_reply() bool {
	m.require(m.sender, 'send') or { return false }
	return true
}

// Pass '' for the first page. An empty result may still have a next cursor.
// The host returns at most limit sorted IDs after the exclusive lower bound.
// The admin pass excludes the caller. The network selection includes it.
pub fn (m AgentMail) list(cursor string) !MailPage {
	before := m.require(m.sender, 'list')!
	candidates := m.host.candidates or { return error(mail_denied) }
	since := m.page_start(cursor)!
	send := m.can_reply()
	mut rows := []MailCandidate{cap: 50}
	mut next := ''
	mut left := 50
	for pass in since.pass .. 4 {
		after := if pass == since.pass { since.after } else { '' }
		if pass == 3 && !send { break }
		ids := if pass == 3 {
			m.owed(after, left + 1) or { return error(mail_denied) }
		} else {
			candidates(mail_passes[pass - 1], after, left + 1) or { return error(mail_denied) }
		}
		if ids.len > left + 1 { return error(mail_denied) }
		mut last := after
		for i, id in ids {
			if id <= last || !mail_id(id) || (pass == 2 && id == m.sender) {
				return error(mail_denied)
			}
			if i == left {
				next = m.next_page(pass, last)!
				break
			}
			if id != m.sender { rows << MailCandidate{pass, id} }
			last = id
		}
		if next != '' { break }
		left = contracts.mail_page_left(left, ids.len)
		if left < 0 { return error(mail_denied) }
		if left == 0 {
			if pass < 3 { next = m.next_page(pass + 1, '')! }
			break
		}
	}
	first := m.listed(rows, send) or { return error(mail_denied) }
	final := m.listed(rows, send) or { return error(mail_denied) }
	if first != final || m.can_reply() != send || m.require(m.sender, 'list')! != before {
		return error(mail_denied)
	}
	return MailPage{final, next}
}
