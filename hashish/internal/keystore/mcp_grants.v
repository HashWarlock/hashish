module keystore

// Pi file-credentials.ts and files-store.ts (MIT, docs/vroom/PI-LICENSE).
// The two credential slots and their selector live entirely in the
// native keystore. Their names are deterministic even on the first put,
// so a crash before selecting never leaves an undiscoverable credential.
import crypto.rand as secure
import hashish.internal.contracts
import os

pub struct McpTokens {
pub:
	access  string
	refresh string
	expires i64
}

pub fn (_ McpTokens) str() string { return '[private MCP grant]' }

pub struct McpRecord {
pub:
	revision string
	tokens   McpTokens
}

pub fn (_ McpRecord) str() string { return '[private MCP record]' }

@[noinit]
pub struct McpGrant {
	dir string
	key string
}

pub fn mcp_grant(directory string, scope string) !McpGrant {
	if !os.is_abs_path(directory) || !os.is_dir(directory) || os.real_path(directory) != directory
		|| !service_token(scope) { return error(unavailable) }
	return McpGrant{directory, 'mcp-files-v1-' + scope}
}

fn (g McpGrant) lock() !MigrationGuard {
	if os.real_path(g.dir) != g.dir { return error(unavailable) }
	return vault_lock(g.dir, g.key) or { return error(unavailable) }
}

fn (t McpTokens) valid() bool {
	return bearer_token(t.access) && t.expires >= 0 && t.refresh.len <= 8192
		&& t.refresh.bytes().all(it >= 33 && it <= 126)
}

fn (g McpGrant) head() !(int, string) {
	text := platform_get(g.key) or { return error(unavailable) }
	if text == '' { return 0, '' }
	if text.len != 65 || text[0] !in [48, 49, 50] || !service_token(text[1..]) {
		return error(unavailable)
	}
	return int(text[0]) - 48, text[1..]
}

fn (g McpGrant) clean(selected int) ! {
	for slot in 1 .. 3 {
		if !contracts.mcp_slot_cleanup(selected, slot) { continue }
		name := g.key + '-' + slot.str()
		if platform_get(name)! == '' { continue }
		platform_delete(name)!
		if platform_get(name)! != '' { return error(unavailable) }
	}
}

fn (g McpGrant) slot(index int, revision string) !McpRecord {
	if index == 0 { return McpRecord{revision, McpTokens{}} }
	text := platform_get(g.key + '-' + index.str()) or { return error(unavailable) }
	parts := text.split('\n')
	if parts.len != 5 || parts[0] != g.key || parts[1] != revision || parts[2].len > 19
		|| parts[2].i64().str() != parts[2] { return error(unavailable) }
	t := McpTokens{parts[3], parts[4], parts[2].i64()}
	if !t.valid() { return error(unavailable) }
	return McpRecord{revision, t}
}

pub fn (g McpGrant) read(recover bool) !McpRecord {
	guard := g.lock()!
	defer { guard.release() }
	index, stamp := g.head()!
	if recover { g.clean(index) or { return error(unavailable) } }
	return g.slot(index, stamp)!
}

// Never invoke network or user-interface callbacks under the guard.
// live is a read-only grant check. A failed switch leaves the previous
// selector authoritative. Cleanup is retried on activation and write.
pub fn (g McpGrant) change(expected string, next McpTokens, remove bool, live fn () bool) !string {
	if !remove && !next.valid() { return error(unavailable) }
	guard := g.lock()!
	defer { guard.release() }
	index, stamp := g.head()!
	if stamp != expected || !live() { return error(unavailable) }
	g.clean(index) or { return error(unavailable) }
	slot := contracts.mcp_next_slot(index, remove)
	revision := secure.bytes(32)!.hex()
	mut checked := remove
	if !remove {
		name := g.key + '-' + slot.str()
		platform_put(name, [g.key, revision, next.expires.str(), next.access, next.refresh].join('\n')) or {
			return error(unavailable)
		}
		record := g.slot(slot, revision)!
		checked = record.tokens == next
	}
	before, current := g.head()!
	if !contracts.mcp_promote_slot(index, slot, remove, before == index && current == stamp,
		live(), checked) {
		if before == index && current == stamp { g.clean(index) or {} }
		return error(unavailable)
	}
	platform_put(g.key, slot.str() + revision) or { return error(unavailable) }
	after, saved := g.head()!
	if after != slot || saved != revision { return error(unavailable) }
	g.clean(after) or { return error(unavailable) }
	return revision
}
