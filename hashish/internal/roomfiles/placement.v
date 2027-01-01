module roomfiles

import hashish.internal.contracts
import hashish.internal.nativefs
import os
import time

// A machine hold may outlive Use. Its current role is checked again on
// every operation, including access to rows already read by a listing.
@[noinit]
pub struct FileHold {
	server  FileServer
	reader  Reader
	request Request
	grant   Grant
}

fn machine_access(g Grant) bool {
	return g.generation > 0 && contracts.workspace_admit(g.member, g.read, g.use_machine, true,
		false, false, false, time.now().unix_milli(), g.expires_ms)
}

pub fn (s FileServer) hold(sign_in string, machine string) !FileHold {
	reader := s.reader(sign_in)!
	binding := s.workspace.scope
	if machine !in binding.mounts { return error(unavailable) }
	req := Request{binding.principal, binding.product, binding.room, machine, '/', 'hold', binding.provider, binding.model_id}
	g := s.workspace.authorize(req)
	if !machine_access(g) || !s.current(reader) { return error(unavailable) }
	return FileHold{s, reader, req, g}
}

fn (h FileHold) active() !Grant {
	fresh := h.server.workspace.authorize(h.request)
	if !contracts.workspace_release(machine_access(h.grant), machine_access(fresh),
		fresh.tools == h.grant.tools, h.grant.generation, fresh.generation)
		|| !h.server.current(h.reader) {
		return error(unavailable)
	}
	return fresh
}

pub fn (h FileHold) role() !string {
	g := h.active()!
	return if g.use_machine { 'use' } else { 'read' }
}

fn logical(path string) !string {
	if !path.starts_with('/') || path.len > 4096 { return error(unavailable) }
	mut names := []string{}
	for name in path.split('/') {
		if name in ['', '.'] { continue }
		if name == '..' {
			if names.len == 0 { return error(unavailable) }
			names.delete_last()
		} else {
			if !component(name) || names.len >= 64 { return error(unavailable) }
			names << name
		}
	}
	result := '/' + names.join('/')
	parts(result)!
	return result
}

struct Selection {
	access Access
	at     nativefs.Located
}

// Links are read as names relative to an already open directory. Resolve
// one at a time, refusing a different mount, unplaced target or cycle.
// The final read and every mutation open the canonical path no-follow.
fn (s FileServer) locate(access Access) !Selection {
	initial := access.lease
	req := initial.request
	root := s.workspace.scope.mounts[req.machine] or { return error(unavailable) }
	mut active := access
	mut required := 0
	for _ in 0 .. 17 {
		names := parts(active.lease.request.path)!
		at := nativefs.locate_under(root, names) or { return error(unavailable) }
		if at.kind != 'link' {
			if at.kind == 'missing' && at.count < required { return error(unavailable) }
			if !s.allowed(active) { return error(unavailable) }
			return Selection{active, at}
		}
		mut link := at.link
		if os.is_abs_path(link) {
			if root == '/' {
				link = logical(link)!
			} else if link == root || link.starts_with(root + '/') {
				link = logical('/' + link[root.len..])!
			} else {
				return error(unavailable)
			}
		} else {
			link = logical('/' + names[..at.count].join('/') + '/' + link)!
		}
		suffix := names[at.count + 1..]
		required = parts(link)!.len + if required > at.count + 1 {
			required - at.count - 1
		} else {
			0
		}
		path := logical(link + '/' + suffix.join('/'))!
		lease := s.workspace.acquire(req.machine, path, req.action)!
		active = Access{ reader: access.reader, lease: lease, source: initial }
	}
	return error(unavailable)
}

fn (h FileHold) select_path(path string, action string) !Selection {
	h.active()!
	lease := h.server.workspace.acquire(h.request.machine, logical(path)!, action)!
	return h.server.locate(Access{ reader: h.reader, lease: lease })!
}

pub struct FileShown {
pub:
	status  string
	message string
	entry   Entry
}

pub fn (h FileHold) show(path string) FileShown {
	failed := FileShown{ status: 'failed', message: 'outsideFolders' }
	found := h.select_path(path, 'info') or { return failed }
	if found.at.kind == 'missing' { return FileShown{ status: 'failed', message: 'notFound' } }
	at := found.access.lease.request.path
	return FileShown{ status: 'found', entry: Entry{at.all_after_last('/'), at, found.at.kind == 'folder', u64(found.at.size), false} }
}

pub fn (h FileHold) read(path string) !File {
	found := h.select_path(path, 'read')!
	row := h.server.workspace.read(h.request.machine, found.access.lease.request.path)!
	if !h.server.allowed(found.access) { return error(unavailable) }
	return row
}

pub fn (h FileHold) search(folder string, query string, options LookupOptions) !FileMatches {
	found := h.select_path(folder, 'search')!
	answer := h.server.workspace.search(h.request.machine, found.access.lease.request.path, query, options)!
	if !h.server.allowed(found.access) { return error(unavailable) }
	return answer
}

pub fn (h FileHold) complete(folder string, prefix string, options LookupOptions) !FileMatches {
	found := h.select_path(folder, 'complete')!
	workspace := h.completion_workspace(found.access)!
	answer := workspace.complete(h.request.machine, found.access.lease.request.path, prefix, options)!
	if !h.server.allowed(found.access) { return error(unavailable) }
	return answer
}

pub fn (h FileHold) folder(path string) !string {
	found := h.select_path(path, 'folder')!
	if found.at.kind != 'folder' { return error(unavailable) }
	return found.access.lease.request.path
}

fn (h FileHold) writable(path string, action string) !Selection {
	if !h.active()!.use_machine { return error(unavailable) }
	found := h.select_path(path, action)!
	if !found.access.lease.grant.use_machine || found.at.kind !in ['missing', 'folder'] {
		return error(unavailable)
	}
	return found
}

pub fn (h FileHold) nearest_folder(path string) ![]string {
	found := h.writable(path, 'nearest_folder')!
	names := parts(found.access.lease.request.path)!
	return names[found.at.count..].clone()
}

pub fn (h FileHold) make_folder(path string) !string {
	found := h.writable(path, 'make_folder')!
	access := found.access
	req := access.lease.request
	root := h.server.workspace.scope.mounts[req.machine] or { return error(unavailable) }
	guard := fn [h, access, req] () bool {
		return h.server.allowed(access) && h.server.workspace.authorize(req).use_machine
	}
	nativefs.create_folders_under(root, parts(req.path)!, guard) or { return error(unavailable) }
	if !guard() { return error(unavailable) }
	return req.path
}

pub struct FileHome {
pub:
	home    string
	scratch string
}

// Only a host-placed logical home and scratch root are visible. Neither
// the process user's operating system home nor any absolute path is sent.
pub fn (h FileHold) home() !FileHome {
	g := h.active()!
	if !g.use_machine || g.home == '' || g.attachments in ['', '/'] { return error(unavailable) }
	parts(g.attachments)!
	home_path := h.folder(g.home)!
	scratch := g.attachments.all_before_last('/') + '/scratch'
	parts(scratch)!
	current := h.active()!
	if !current.use_machine || current.home != g.home || current.attachments != g.attachments {
		return error(unavailable)
	}
	return FileHome{home_path, scratch}
}

// Use an explicit index if supplied. For local completion, forward at
// most the pinned count of names, including aliases, to the same ranker.
// Directory enumeration runs on the bounded worker. The worker never
// invokes a host callback or reads a symbolic link target.
fn (h FileHold) completion_workspace(access Access) !Workspace {
	w := h.server.workspace
	if w.index != none { return w }
	req := access.lease.request
	root := w.scope.mounts[req.machine] or { return error(unavailable) }
	names := parts(req.path)!
	index := fn [root, names] (query FileIndexRequest) !FileIndexResult {
		mut count := &EntryCount{}
		limit := query.max_entries
		timer := time.new_stopwatch()
		rows := nativefs.named_entries_under(root, names, component, limit, fn [mut count, limit, timer] () bool {
			if count.scanned == limit || timer.elapsed().milliseconds() >= 2000 {
				count.cut = true
				return false
			}
			count.scanned++
			return true
		})!
		mut links := []FileIndexLink{}
		mut entries := []Entry{}
		for name, item in rows {
			if item.link {
				links << FileIndexLink{ name: name }
			} else {
				entries << Entry{ path: name, folder: item.folder }
			}
		}
		return FileIndexResult{ entries: entries, links: links, truncated: count.cut }
	}
	resolve_entry := fn [h, req] (name string) !FileIndexLink {
		got := h.select_path(lookup_join(req.path, name), 'list')!
		if got.at.kind !in ['file', 'folder'] { return error(unavailable) }
		kind := if got.at.kind == 'folder' { 'directory' } else { 'file' }
		return FileIndexLink{name, got.access.lease.request.path, kind}
	}
	return Workspace{ ...w, index: index, place: resolve_entry }
}

struct EntryCount {
mut:
	scanned int
	cut     bool
}
