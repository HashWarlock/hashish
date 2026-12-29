module testing

import hashish.internal.model { field, str_field }
import json2

// The fixture board is an ordinary inheritable kind. No locked seeds,
// singletons, override kinds or retained configuration files are installed.
fn (v &PeopleView) available_item(at string, id string) bool {
	home := v.item_home(id)
	if !v.live_place(at) || !v.live_place(home) { return false }
	mut step := at
	for depth := 0; depth <= v.config.workspaces.len; depth++ {
		if step == home { return true }
		if step == v.config.pi { return false }
		if entry := v.docs['switch/' + step + '/' + id] {
			if field(entry.as_map(), 'shown') != json2.Any(true) { return false }
		} else if 'hidden/' + step in v.docs {
			return false
		}
		step = v.config.parents[step] or { v.config.pi }
	}
	return false
}

fn (v &PeopleView) validate_switch(key string, row map[string]json2.Any) ! {
	place := str_field(row, 'workspace')
	id := str_field(row, 'thing')
	if !v.known(place) { return error(unavailable) }
	if key == 'hidden/' + place && row.len == 1 { return }
	if key != 'switch/' + place + '/' + id || row.len != 3 || v.item_home(id) == ''
		|| field(row, 'shown') !is bool || place == v.config.pi {
		return error(unavailable)
	}
}

fn (mut v PeopleView) item_switch(method string, args map[string]json2.Any) ! {
	at := str_field(args, 'workspace')
	if !v.live_place(at) { return error(unavailable) }
	if method == 'setDefaults' {
		key := 'hidden/' + at
		if args.len != 2 || field(args, 'showsThings') !is bool { return error(unavailable) }
		if field(args, 'showsThings') == json2.Any(true) {
			v.docs.delete(key)
		} else {
			v.docs[key] = json2.Any({
				'workspace': json2.Any(at)
			})
		}
		return
	}
	item := field(args, 'item')
	if at == v.config.pi || item !is map[string]json2.Any || args.len != 2 + int('shown' in args)
		|| item.as_map().len != 2 || str_field(item.as_map(), 'kind') != 'thing' {
		return error(unavailable)
	}
	parent := v.config.parents[at] or { v.config.pi }
	id := str_field(item.as_map(), 'thing')
	if !v.available_item(parent, id) { return error(unavailable) }
	key := 'switch/' + at + '/' + id
	if 'shown' !in args {
		v.docs.delete(key)
		return
	}
	v.docs[key] = json2.Any({
		'workspace': json2.Any(at)
		'thing':     id
		'shown':     field(args, 'shown')
	})
}

fn (mut v PeopleView) item_edit(method string, args map[string]json2.Any) ! {
	id := str_field(args, 'thing')
	key := 'thing/' + id
	mut row := v.row(key)!.clone()
	if !v.live_place(v.item_home(id)) { return error(unavailable) }
	if method == 'rename' {
		if args.len != 2 { return error(unavailable) }
		row['name'] = field(args, 'name')
	} else {
		dest := str_field(args, 'workspace')
		if args.len != 3 || v.item_home(id) != str_field(args, 'from') || !v.live_place(dest)
			|| dest == v.item_home(id) {
			return error(unavailable)
		}
		row['workspace'] = dest
		// Post-write validation also checks all group grants at the new home.
		for name, doc in v.docs {
			if !name.starts_with('role/' + id + '/agent/') || str_field(doc.as_map(), 'role') == 'none' {
				continue
			}
			v.close_session(name.all_after_last('/'), dest)!
		}
	}
	v.docs[key] = json2.Any(row)
}

fn (mut v PeopleView) close_session(session string, home string) ! {
	if session == home || !v.known(session) { return }
	v.set_private({
		'workspace': json2.Any(session)
		'private':   true
	})!
}
