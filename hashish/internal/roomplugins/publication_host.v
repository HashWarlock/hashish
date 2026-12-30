module roomplugins

import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.storage
import json2
import os
import sync

@[heap]
struct PublicationHost {
	root      string
	scope     string
	principal string
	control   SourceControl
	review    SourceReviewer @[required]
	gate      &sync.Mutex = sync.new_mutex()
mut:
	state  PublicationSnapshot
	closed bool
}

// A host owns its controller exclusively. The reviewer and grant callbacks
// run synchronously under its lock and must not reenter the host.
@[noinit]
pub struct SourceHost {
	host &PublicationHost
}

pub fn source_host(root string, product string, principal string, started i64, owner fn () i64,
	clock fn () i64, review SourceReviewer) !SourceHost {
	if !roomfs.valid_product(product) || !os.is_abs_path(root) || os.norm_path(root) != root || os.is_link(root)
		|| !os.is_dir(root) {
		return error(publication_unavailable)
	}
	control := source_control(root, product, principal, started, owner, clock)!
	mut s := &PublicationHost{
		root:      root
		principal: principal
		scope:     model.sha('vroom-publication/' + product)
		control:   control
		review:    review
	}
	s.refresh() or {
		control.close()
		return error(publication_unavailable)
	}
	return SourceHost{s}
}

fn (s &PublicationHost) authorized() bool {
	return !s.closed && s.control.desk.authorized()
}

fn (mut s PublicationHost) stop() {
	s.closed = true
	s.control.close()
	s.state = PublicationSnapshot{}
}

pub fn (host SourceHost) close() {
	mut s := host.host
	s.gate.lock()
	defer { s.gate.unlock() }
	s.stop()
}

fn (s &PublicationHost) folder_key(raw string, base string) !string {
	text := raw.trim_string_left('dir:')
	if !source_safe_text(text) || '..' in text.replace('\\', '/').split('/')
		|| (base != '' && (!os.is_abs_path(base) || !source_safe_text(base))) {
		return error(source_invalid)
	}
	parent := if base == '' { s.root } else { os.norm_path(base) }
	prefix := s.root + os.path_separator
	if parent != s.root && !parent.starts_with(prefix) { return error(source_invalid) }
	full := if os.is_abs_path(text) {
		os.norm_path(text)
	} else {
		os.norm_path(os.join_path(parent, text))
	}
	if !full.starts_with(prefix) { return error(source_invalid) }
	relative := full[prefix.len..].replace(os.path_separator, '/')
	if relative.all_before('/') in ['.hashstack', '.git'] || storage.local(s.root, relative)! != full {
		return error(source_invalid)
	}
	return 'dir:' + full
}

fn (s &PublicationHost) identity(text string, base string) !(string, string) {
	if text.starts_with('git:') || text.starts_with('npm:') || text.starts_with('https://') {
		spec := remote_spec(text)!
		return spec.query.origin, spec.request
	}
	if text.contains('://') { return error(source_invalid) }
	key := s.folder_key(text, base)!
	return key, key
}

fn (item PublicationItem) listing() !json2.Any {
	return {
		'source':     json2.Any(item.key)
		'request':    item.request
		'label':      item.key
		'revision':   item.revision
		'layer':      'app'
		'case':       'current'
		'repository': source_repository(item.key)
		'admitted':   true
		'pinned':     item.pinned
		'state':      json2.Any({
			'kind': json2.Any('ready')
		})
		'running':    source_body(item.artifact)!
		'boundary':   []json2.Any{}
		'shadows':    []json2.Any{}
	}
}

fn (item PublicationItem) description() json2.Any {
	meta := read_manifest(item.manifest, false)
	return {
		'name':        json2.Any(meta.name)
		'title':       meta.title
		'description': meta.description
		'version':     meta.version
		'requires':    model.strings_any(meta.requires)
	}
}

fn (s &PublicationHost) observe_inventory() ! {
	mut rows := []json2.Any{}
	mut plugins := []json2.Any{}
	for item in s.state.items {
		rows << item.listing()!
		plugins << json2.Any({
			'plugin':   json2.Any(source_repository(item.key) + '/package')
			'manifest': item.description()
			'verdict':  json2.Any({
				'kind': json2.Any('chosen')
			})
			'switch':   json2.Any({
				'kind': json2.Any(if item.required { 'required' } else { 'optional' })
				'on':   json2.Any(item.enabled)
			})
		})
	}
	s.control.observe(model.encode({
		'kind':    json2.Any('ready')
		'sources': json2.Any(rows)
		'plugins': json2.Any(plugins)
	}))!
}

fn (mut s PublicationHost) refresh() ! {
	if !s.authorized() { return error(publication_unavailable) }
	next := s.read_snapshot()!
	if next.revision < s.state.revision || (next.revision == s.state.revision && next.items != s.state.items) {
		return error(publication_changed)
	}
	s.state = next
	s.observe_inventory()!
}

pub fn (host SourceHost) status() !string {
	mut s := host.host
	s.gate.lock()
	defer { s.gate.unlock() }
	s.refresh() or {
		s.stop()
		return error(publication_unavailable)
	}
	mut enabled := map[string]json2.Any{}
	for item in s.state.items { enabled[item.name] = json2.Any(item.enabled) }
	view := source_body(s.control.status()!)!
	return model.encode({
		'revision':  json2.Any(s.state.revision)
		'enabled':   json2.Any(enabled)
		'rows':      source_value(view, 'rows')
		'available': source_value(view, 'available')
		'updates':   source_value(view, 'updates')
	})
}

fn (s &PublicationHost) request(args json2.Any) json2.Any {
	key, request := s.identity(source_key(args), source_text(args, 'base')) or {
		return source_problem('refused', 'Invalid plugin source')
	}
	return {
		'kind':    json2.Any('request')
		'source':  json2.Any(key)
		'request': json2.Any(request)
	}
}

fn (s &PublicationHost) stage(args json2.Any) json2.Any {
	item := s.package_for(source_text(args, 'request'), source_value(args, 'target')) or {
		return source_problem('refused', 'Plugin source unavailable or unapproved')
	}
	before := s.state.by_key(item.key) or { PublicationItem{} }
	if before.key == '' && item.key in s.state.conflicts([item]) {
		return source_problem('refused', 'Another source owns this plugin name')
	}
	info := item.description()
	mut staged := {
		'kind':     json2.Any('staged')
		'source':   json2.Any(item.key)
		'label':    json2.Any(item.key)
		'request':  json2.Any(item.request)
		'artifact': source_body(item.artifact) or { return source_problem('refused', source_invalid) }
		'review':   json2.Any(item.digest)
		'required': json2.Any(item.required)
		'pinned':   json2.Any(item.pinned)
		'against':  json2.Any({
			'revision': json2.Any(before.revision)
		})
		'plugins':  json2.Any([json2.Any({
			'manifest': info
			'requires': source_value(info, 'requires')
		})])
		'offered':  json2.Any(model.strings_any(s.state.offered(item)))
		'warnings': json2.Any([]json2.Any{})
	}
	// The host never takes ownership of the reviewer's working directory.
	// This private handle identifies metadata only, never a path to delete.
	if !item.key.starts_with('dir:') { staged['copy'] = json2.Any(item.digest) }
	return staged
}

fn (s &PublicationHost) check_package(key string) json2.Any {
	now := s.state.by_key(key) or { return source_problem('failed', publication_unavailable) }
	next := s.package_for(now.request, json2.null) or { return source_problem('failed', publication_unavailable) }
	if now.artifact == next.artifact {
		return {
			'kind': json2.Any('current')
		}
	}
	value := source_body(next.artifact) or { return source_problem('failed', publication_unavailable) }
	return {
		'kind':    json2.Any('available')
		'to':      value
		'blocked': json2.Any(json2.null)
	}
}
