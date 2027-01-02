module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles
import json2

// The install default uses ViewId. The opening column on a workspace
// has a different wire type. It accepts a bounded view or app reference.
fn app_identifier(app string) bool {
	if app.len > 256 { return false }
	mut state := 0
	for c in app {
		symbol := if c >= `a` && c <= `z` {
			1
		} else if c >= `0` && c <= `9` {
			2
		} else if c == `-` {
			3
		} else if c == `.` {
			4
		} else {
			0
		}
		state = contracts.app_transition(state, symbol)
	}
	return contracts.app_complete(app.len, state)
}

fn open_target(value json2.Any) !json2.Any {
	if value == json2.Any(json2.null) { return json2.Any(json2.null) }
	if value !is map[string]json2.Any { return error(unavailable) }
	row := value.as_map()
	kind := str_field(row, 'kind')
	id := field(row, kind)
	if kind !in ['view', 'app'] || row.len != 2 || id !is string { return error(unavailable) }
	mut units := 0
	for c in str_field(row, kind).runes() {
		units += if c > 0xffff { 2 } else { 1 }
		if units > 256 { return error(unavailable) }
	}
	if units == 0 { return json2.Any(json2.null) }
	return value
}

fn (v &PeopleView) opens_with(at string) json2.Any {
	if row := v.docs['opening/' + at] { return field(row.as_map(), 'opensWith') }
	if str_field(v.workspace_row(at), 'kind') == 'test.session' {
		return json2.Any({
			'kind': json2.Any('view')
			'view': 'test.view'
		})
	}
	return json2.Any(json2.null)
}

pub struct HomeChoice {
pub:
	app     string
	can_set bool
}

@[noinit]
pub struct HeldHome {
	host  Host
	actor Actor
}

pub fn (h Host) hold_default_app(header string, ctx context.Context) !HeldHome {
	t := h.things_store(ctx)!
	home := HeldHome{h, t.people_identity(header)!}
	home.read(ctx)!
	return home
}

pub fn (h HeldHome) read(ctx context.Context) !HomeChoice {
	t := h.host.things_store(ctx)!
	raw := t.people_as(h.actor, 'readHome', '{}', ctx)!
	return json2.decode[HomeChoice](raw, strict: true)!
}

pub fn (h HeldHome) set_app(app string, ctx context.Context) ! {
	t := h.host.things_store(ctx)!
	t.people_as(h.actor, 'setDefaultApp', encode({
		'app': json2.Any(app)
	}), ctx)!
}

pub fn (t TestThings) offer_default_app(app string, ctx context.Context) ! {
	t.request('offerDefaultApp', encode({
		'app': json2.Any(app)
	}), ctx)!
}

// An inert ancestor is on the reader's route. It does not give the
// reader a workspace role or the right to rename the workspace.
pub fn (t TestThings) opening(header string, at string, ctx context.Context) !string {
	return t.people_call(header, 'readOpening', encode({
		'workspace': json2.Any(at)
	}), ctx)!
}

pub fn (w HeldWorkspace) set_opening(target string, ctx context.Context) ! {
	t := w.host.things_store(ctx)!
	t.people_as(w.actor, 'setOpensWith', encode({
		'workspace': json2.Any(w.at)
		'opensWith': thing_json(target)!
	}), ctx)!
}

struct SettingCheck {
	actor       Actor
	method      string
	at          string
	row         string
	mark        string
	declaration string
	subject     string
}

fn (v &PeopleView) setting_allowed(check SettingCheck) !bool {
	actor := check.actor
	trusted := actor.kind == 'server' && check.method == 'setMark'
	if !trusted && (actor.kind != 'person' || actor.sign_in == '' || 'person/' + actor.id !in v.docs) {
		return false
	}
	if check.method == 'setDefaultApp' { return v.owner_flag(actor.id) }
	if !v.live_place(check.at) { return false }
	p := if trusted { v.roles_for(check.subject)! } else { v.projection(actor)! }
	if check.method == 'setMark' && check.row != check.at {
		if v.known(check.row) || !v.available_item(check.at, check.row) { return false }
		return v.on_item(p, check.at, check.row)!.role != 'none'
	}
	level := roomroles.decide(p.own, p.groups, v.walk(check.at)!, p.grants)!.role
	if check.method == 'setMark' { return level != 'none' }
	return check.method == 'setOpensWith' && contracts.workspace_open_edit(true, false, true, roomroles.ranks.index(level))
}

fn (d &PeopleDirectory) setting_turn(check SettingCheck, prior &PeopleView, opened i64) ! {
	same := check.mark == '' || d.settings.current_mark(check.mark) == check.declaration
	if !contracts.setting_commit(opened, prior.now, check.actor.kind == 'server' || d.host.signed_person(check.actor), prior.setting_allowed(check)!, same) {
		return error(unavailable)
	}
}

fn (v &PeopleView) read_opening(method string, actor Actor, args map[string]json2.Any) !string {
	if actor.kind != 'person' || 'person/' + actor.id !in v.docs { return error(unavailable) }
	if method == 'readHome' {
		if args.len != 0 { return error(unavailable) }
		app := if row := v.docs['home'] { str_field(row.as_map(), 'app') } else { '' }
		return json2.encode(HomeChoice{app, v.owner_flag(actor.id)})
	}
	at := str_field(args, 'workspace')
	if args.len != 1 { return error(unavailable) }
	v.scope_access(actor, at)!
	return encode(v.opens_with(at))
}

fn (mut v PeopleView) write_opening(method string, actor Actor, args map[string]json2.Any) !json2.Any {
	trusted := actor.kind == 'server'
	at := str_field(args, 'workspace')
	check := SettingCheck{ actor: actor, method: method, at: at }
	if !trusted {
		if !v.setting_allowed(check)! { return error(unavailable) }
		v.setting = check
	}
	if method == 'setOpensWith' {
		if args.len != 2 || 'opensWith' !in args || !v.live_place(at) { return error(unavailable) }
		target := open_target(field(args, 'opensWith'))!
		v.docs['opening/' + at] = json2.Any({
			'workspace': json2.Any(at)
			'opensWith': target
		})
	} else {
		app := str_field(args, 'app')
		if args.len != 1 { return error(unavailable) }
		action := contracts.home_choice(app_identifier(app), trusted, actor.kind == 'person', v.owner_flag(actor.id),
			method == 'offerDefaultApp', 'home' in v.docs)
		if action == 0 { return error(unavailable) }
		if action == 2 {
			v.docs['home'] = json2.Any({
				'app': json2.Any(app)
			})
		}
	}
	return json2.Any(json2.null)
}
