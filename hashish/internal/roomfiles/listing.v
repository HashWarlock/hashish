module roomfiles

import hashish.internal.contracts
import hashish.internal.nativefs

// Listings are snapshots. A second page is taken from that same snapshot,
// unless an upload invalidates it or the caller requests a refresh.
@[noinit]
pub struct FileListing {
	hold        FileHold
	path        string
	folders     bool
	show_hidden bool
	access      ?Access
	message     string
	rows        []Entry
	shown       int
	revision    u64
}

pub struct FilePage {
pub:
	status  string
	message string
	count   int
	rows    []Entry
}

pub fn (h FileHold) listing(path string, folders bool, show_hidden bool) FileListing {
	start := FileListing{ hold: h, path: path, folders: folders, show_hidden: show_hidden }
	return start.refresh()
}

fn (l FileListing) failure(message string) FileListing {
	return FileListing{
		hold:        l.hold
		path:        l.path
		folders:     l.folders
		show_hidden: l.show_hidden
		message:     message
	}
}

pub fn (l FileListing) refresh() FileListing {
	found := l.hold.select_path(l.path, 'list') or { return l.failure('outsideFolders') }
	if found.at.kind == 'missing' { return l.failure('notFound') }
	if found.at.kind != 'folder' { return l.failure('notFolder') }
	req := found.access.lease.request
	root := l.hold.server.workspace.scope.mounts[req.machine] or { return l.failure('outsideFolders') }
	names := parts(req.path) or { return l.failure('outsideFolders') }
	revision := l.hold.server.revision(req)
	raw := nativefs.named_entries_under(root, names, component, 16384, fn () bool { return true }) or {
		return l.failure('readFailed')
	}
	rows := sorted_entries(req, l.folders, l.show_hidden, raw)
	if !l.hold.server.allowed(found.access) { return l.failure('outsideFolders') }
	return FileListing{
		...l
		access:   found.access
		revision: revision
		message:  ''
		rows:     rows
		shown:    contracts.file_page(rows.len, 0, false, true)
	}
}

fn (l FileListing) authorized() bool {
	access := l.access or { return false }
	l.hold.active() or { return false }
	return l.hold.server.allowed(access)
}

fn (l FileListing) current() FileListing {
	access := l.access or { return l }
	if !l.authorized() { return l.failure('outsideFolders') }
	if l.revision == l.hold.server.revision(access.lease.request) { return l }
	return l.refresh()
}

pub fn (snapshot FileListing) more() FileListing {
	l := snapshot.current()
	if l.message != '' { return l }
	if !l.authorized() { return l.failure('outsideFolders') }
	return FileListing{ ...l, shown: contracts.file_page(l.rows.len, l.shown, true, true) }
}

pub fn (snapshot FileListing) view() FilePage {
	l := snapshot.current()
	if l.message != '' { return FilePage{ status: 'failed', message: l.message } }
	if !l.authorized() { return FilePage{ status: 'failed', message: 'outsideFolders' } }
	return FilePage{ status: 'read', count: l.rows.len, rows: l.rows[..l.shown].clone() }
}
