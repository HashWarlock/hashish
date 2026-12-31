module mcpclient

// Pi file-credentials, own and file-auth (MIT, docs/vroom/PI-LICENSE).
// The trusted OAuth adapter performs registration and exchange only at
// the approved machine. Only the native keystore receives the token pair.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.keystore
import hashish.internal.model
import os
import sync
import time

pub struct FileTokens {
pub:
	access  string
	refresh string
	expires i64
}

pub fn (_ FileTokens) str() string { return '[private MCP tokens]' }

pub struct FileLoginStatus {
pub:
	revision  string
	signed_in bool
}

@[noinit]
pub struct FileLogin {
	workspace durable.McpFileWorkspace
	store     keystore.McpGrant
	rotation  &sync.Mutex
	server    string
	name      string
	url       string
	machine   string
	binding   string
	files     string
	managed   ?ManagedGrant
	use       fn (string, string, string, string, string) i64 @[required]
	renew     fn (string, string, string) !FileTokens @[required]
}

pub fn (_ FileLogin) str() string { return '[private MCP account]' }

struct LoginAccess {
	view durable.McpAccountScope
	use  i64
}

fn canonical_oauth_host(host string) !bool {
	parts := host.split('.')
	// Refuse alternate numerical IP encodings rather than letting a
	// platform normalize a public-looking name to a local destination.
	numeric := parts.last().bytes().all(it.is_digit()) || parts.last().starts_with('0x')
	if numeric && (parts.len != 4 || parts.any(it.len > 3 || !it.bytes().all(it.is_digit())
		|| it.int() > 255 || it.int().str() != it)) {
		return error(refused)
	}
	return host == 'localhost' || (numeric && parts[0] == '127')
}

fn file_server_key(alias string, url string, machine string) !string {
	if !model.valid_uuid(machine) || alias.len !in 1 .. 129
		|| !alias.bytes().all(it.is_alnum() || it in [45, 95])
		|| !endpoint(url, url.starts_with('https://'), url.starts_with('http://127.0.0.1:')) {
		return error(refused)
	}
	authority, path := url.all_after('://').split_once('/') or { return error(refused) }
	host := authority.all_before(':')
	local := canonical_oauth_host(host)!
	canonical := if (url.starts_with('https://') && authority.ends_with(':443'))
		|| (url.starts_with('http://') && authority.ends_with(':80')) {
		url.all_before('://') + '://' + host + '/' + path
	} else { url }
	return 'mcp__' + file_namespace(alias) + '|' + canonical + if local { '|' + machine } else { '' }
}

// use receives principal, product, room, machine and registration digest.
// Its generation changes on every replacement or revocation. renew runs
// only in the trusted host, outside all keyring and workspace locks.
pub fn file_login(w durable.McpFileWorkspace, peer Peer, machine string,
	use fn (string, string, string, string, string) i64,
	renew fn (string, string, string) !FileTokens) !FileLogin {
	return new_file_login(w, peer, machine, use, renew, none)!
}

fn new_file_login(w durable.McpFileWorkspace, peer Peer, machine string,
	use fn (string, string, string, string, string) i64,
	renew fn (string, string, string) !FileTokens, managed ?ManagedGrant) !FileLogin {
	if peer.kind()! != 1 || (peer.alias != '' && peer.alias != peer.name) { return error(refused) }
	view := w.account_scope()!
	bound := binding(view.principal, view.product, peer)!
	key := file_server_key(peer.name, peer.url, machine)!
	dir := os.real_path(view.directory)
	mut scope := model.sha(['mcp-files-v1', dir, view.principal, view.product, view.files, peer.id, key].join('\x00'))
	if account := managed {
		scope = model.sha(['mcp-oauth-v1', scope, account.key].join('\x00'))
	}
	store := keystore.mcp_grant(dir, scope[7..]) or { return error(refused) }
	login := FileLogin{w, store, sync.new_mutex(), peer.id, peer.name, peer.url, machine, bound, view.files, managed, use, renew}
	live := login.access(false)!
	// Activation sweeps a previous process's unselected or retired slot.
	store.read(true) or { return error(refused) }
	if !login.current(live, false) { return error(refused) }
	return login
}

fn (l FileLogin) access(write bool) !LoginAccess {
	view := l.workspace.account_scope() or { return error(refused) }
	if view.files != l.files || (write && view.edit <= 0) { return error(refused) }
	approval := if account := l.managed { account.provider.approval(l.binding) } else { l.binding }
	grant := l.use(view.principal, view.product, view.room, l.machine, approval)
	if grant <= 0 { return error(refused) }
	return LoginAccess{view, grant}
}

fn (l FileLogin) current(old LoginAccess, write bool) bool {
	live := l.access(write) or { return false }
	return old == live
}

pub fn (l FileLogin) status() !FileLoginStatus {
	grant := l.access(false)!
	record := l.store.read(false) or { return error(refused) }
	if !l.current(grant, false) { return error(refused) }
	usable := record.tokens.expires == 0 || record.tokens.expires > time.now().unix() || record.tokens.refresh != ''
	return FileLoginStatus{record.revision, record.tokens.access != '' && usable}
}

fn (l FileLogin) replace(grant LoginAccess, expected string, next FileTokens, drop bool, human bool) ! {
	l.select_grant(grant, expected, next, drop, human, fn () bool { return true })!
}

fn (l FileLogin) select_grant(grant LoginAccess, expected string, next FileTokens, drop bool, human bool,
	active fn () bool) ! {
	if !drop && (next.access == '' || (next.expires != 0 && next.expires <= time.now().unix())) {
		return error(refused)
	}
	value := keystore.McpTokens{next.access, next.refresh, next.expires}
	l.store.change(expected, value, drop, fn [l, grant, human, active] () bool {
		return active() && l.current(grant, human)
	}) or { return error(refused) }
}

// Sign-in starts and finishes in the authenticated person's grant. The
// supplied callback completes one OAuth attempt for this exact destination.
// Never pass callbacks, token material or credential IDs through tools.
pub fn (l FileLogin) sign_in(expected string, exchange fn (string, string) !FileTokens) ! {
	if l.managed != none { return error(refused) }
	grant := l.access(true)!
	if l.status()!.revision != expected || !l.current(grant, true) { return error(refused) }
	result := exchange(l.url, l.machine) or { return error(refused) }
	l.replace(grant, expected, result, false, true)!
}

pub fn (l FileLogin) sign_out(expected string) ! {
	grant := l.access(true)!
	l.replace(grant, expected, FileTokens{}, true, true)!
	l.forget_challenge()
}

// A successful rotation affects only a future request. No MCP call is
// retried. An empty access token is the adapter's definitive refusal.
// A transport error is transient and leaves the selected entry alone.
fn (l FileLogin) rotate(grant LoginAccess, record keystore.McpRecord) ! {
	// Copies of the same login cannot spend a refresh grant twice.
	// Never wait on another callback, including a reentrant callback.
	mut gate := l.rotation
	if !gate.try_lock() { return error(refused) }
	defer { gate.unlock() }
	if l.status()!.revision != record.revision { return error(refused) }
	mut next := FileTokens{}
	if record.tokens.refresh != '' {
		if !l.current(grant, false) { return error(refused) }
		if account := l.managed {
			l.renew_managed(account, grant, record)!
			return
		}
		next = l.renew(l.url, l.machine, record.tokens.refresh) or { return error(refused) }
	}
	l.replace(grant, record.revision, next, next.access == '', false)!
}

fn (l FileLogin) unauthorized(stale string) ! {
	grant := l.access(false)!
	record := l.store.read(false) or { return error(refused) }
	action := contracts.mcp_renewal(record.revision == stale && l.current(grant, false),
		record.tokens.access != '', record.tokens.expires, time.now().unix(), true, record.tokens.refresh != '')
	if action == 0 || record.tokens.access == '' { return error(refused) }
	l.rotate(grant, record)!
}

fn (l FileLogin) bearer(before bool) !(string, string) {
	grant := l.access(false)!
	mut record := l.store.read(false) or { return error(refused) }
	action := contracts.mcp_renewal(l.current(grant, false), record.tokens.access != '',
		record.tokens.expires, time.now().unix(), false, record.tokens.refresh != '')
	if before && (action == 2 || (action == 3 && record.tokens.access != '')) {
		l.rotate(grant, record)!
		record = l.store.read(false) or { return error(refused) }
	} else if action != 1 { return error(refused) }
	if record.tokens.access == '' || !l.current(grant, false)
		|| (record.tokens.expires != 0 && record.tokens.expires <= time.now().unix()) {
		return error(refused)
	}
	return record.tokens.access, record.revision
}
