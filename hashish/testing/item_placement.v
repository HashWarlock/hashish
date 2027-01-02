module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// For an override kind, a switch hides the whole inherited kind by
// default. Explicit shows still win. Process each ancestor once so a
// switch left behind by a move can only affect items still coming down.
fn (v &PeopleView) available_default(at string, id string) bool {
	kind := v.row_kind(id)
	steps := v.walk(at) or { return false }
	mut homes := map[string]string{}
	for key, doc in v.docs {
		if key.starts_with('thing/') && str_field(doc.as_map(), 'kind') == kind {
			homes[str_field(doc.as_map(), 'workspace')] = key.all_after('/')
		}
	}
	mut inherited := []string{}
	for i := steps.len - 1; i >= 0; i-- {
		here := steps[i].at
		prefix := 'switch/' + here + '/'
		quiet := 'hidden/' + here in v.docs
		mut suppressed := false
		for item in inherited {
			if s := v.docs[prefix + item] {
				if field(s.as_map(), 'shown') == json2.Any(false) { suppressed = true }
			}
		}
		mut visible := []string{}
		for item in inherited {
			entry := v.docs[prefix + item] or { json2.Any(json2.null) }
			switched := prefix + item in v.docs
			shown := switched && field(entry.as_map(), 'shown') == json2.Any(true)
			if contracts.making_inherit(true, quiet, true, suppressed, switched, shown) {
				visible << item
			}
		}
		if local := homes[here] { visible << local }
		inherited = visible.clone()
	}
	return id in inherited
}

fn (v &PeopleView) available_item(at string, id string) bool {
	if v.locks.len > 0 && v.lock_block(v.row_kind(id), id) != '' { return false }
	home := v.item_home(id)
	if !v.live_place(at) || !v.live_place(home) { return false }
	if v.single_kind(v.row_kind(id)) { return v.available_default(at, id) }
	mut step := at
	for depth := 0; depth <= 128; depth++ {
		if step == home { return true }
		if step == v.config.pi { return false }
		switch_key := 'switch/' + step + '/' + id
		shown := if entry := v.docs[switch_key] {
			field(entry.as_map(), 'shown') == json2.Any(true)
		} else {
			false
		}
		if !contracts.placement_visible(true, 'hidden/' + step in v.docs, v.guarded_item(id), switch_key in v.docs, shown) {
			return false
		}
		step = v.parent_of(step)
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
	parent := v.parent_of(at)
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
		v.check_item_destination(row, dest)!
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
	if !v.known(session) || 'private/' + session in v.docs { return }
	if contracts.making_privacy(false, session != home, false) != 1 {
		return
	}
	v.set_private({
		'workspace': json2.Any(session)
		'private':   true
	})!
}
