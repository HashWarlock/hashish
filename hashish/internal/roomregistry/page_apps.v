module roomregistry

import hashish.internal.contracts
import json2

pub struct AppOptions {
pub:
	unlisted bool
	settings bool
	piece    []string
}

fn valid_page_app(kind Kind, app AppOptions) bool {
	if kind != .page_apps { return !app.settings && !app.unlisted && app.piece.len == 0 }
	if app.piece.len > 32 || (!app.settings && app.piece.len > 0) { return false }
	for s in app.piece {
		if s.len == 0 || s.len > 128 || s in ['.', '..']
			|| !s.bytes().all(it.is_alnum() || it in [45, 46, 64, 95, 126]) { return false }
	}
	return true
}

// Only a currently authorized registry supplies the available apps. The
// caller must render through draw_app, since a snapshot grants no rights.
pub struct AppSnapshot {
pub:
	apps    PageApps
	entries []Entry
}

pub fn (r Registry) page_apps() !AppSnapshot {
	if r.core.scope.kind != .page_apps { return error(refused) }
	return apps_of(r.read()!)
}

fn apps_of(view View) AppSnapshot {
	mut entries := []PageApp{}
	for row in view.entries {
		options := row.item.app
		entries << PageApp{row.item.key, options.settings, options.piece.clone(), !options.unlisted}
	}
	return AppSnapshot{PageApps{ entries: entries }, view.entries}
}

// A navigation event carries the original ticket. A later owner of the
// same name cannot receive an event dispatched for a withdrawn app.
pub fn (r Registry) draw_app(entry Entry, run fn (Entry) !json2.Any) !json2.Any {
	view := r.page_apps()!
	matches := view.entries.any(it == entry)
	if contracts.page_app_display(r.core.scope.principal != '', r.core.scope.product != '',
		entry.ticket > 0, matches) != 2 { return error(refused) }
	return r.invoke_entry(entry, run)
}
