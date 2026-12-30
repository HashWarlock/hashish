module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

pub const maker_note = 'You get no role of your own on what you make: your role at its place decides what you may do with it.'
const elevation_help = 'pi__things__workspace__ask_elevation asks for Admin for your session or a place above it'

fn absent_place(at string) IError {
	return error(at + ' is no place you have a role in (pi__things__workspace__workspaces lists them; ' + elevation_help + ')')
}

// Keep the authenticated session. Resolve a new target, never an arbitrary
// party or a session named in a model argument.
fn (w HeldWorkspace) agent_place(at string, ctx context.Context) !HeldWorkspace {
	if w.actor.kind != 'worker' || w.actor.id != w.at { return error(unavailable) }
	here, _, _, _ := w.read_workspace(ctx)!
	if here.row_kind(w.at) != 'test.session' { return error(unavailable) }
	if at == '' || at == w.at { return w }
	place := HeldWorkspace{w.host, w.actor, at}
	place.read_workspace(ctx) or { return absent_place(at) }
	return place
}

pub struct EffectiveThing {
pub:
	thing string
	name  string
}

// Walk nearest first. Visibility includes inherited switches. Recheck
// the item at the selected workspace on a fresh read before releasing it.
pub fn (w HeldWorkspace) in_effect_at(workspace string, kind string, ctx context.Context) !EffectiveThing {
	place := w.agent_place(workspace, ctx)!
	v, r, read, origin := place.read_workspace(ctx)!
	if kind !in ['test.defaults', 'test.board', 'test.guide'] || (kind == 'test.board' && v.boards_absent) {
		return error(unavailable)
	}
	mut effective_id := ''
	keys := sorted_keys(v.docs.keys()).reverse()
	for step in v.walk(place.at)! {
		for key in keys {
			if !key.starts_with('thing/') { continue }
			id := key.all_after('/')
			if v.item_home(id) != step.at || v.row_kind(id) != kind || !v.available_item(place.at, id) {
				continue
			}
			if v.on_item(r.viewer, place.at, id)!.role == 'none' { continue }
			effective_id = id
			break
		}
		if effective_id != '' { break }
	}
	current, access, now, active := place.read_workspace(ctx)!
	same := read.serial == now.serial && read.generation == now.generation && now.opened >= read.opened && active == origin && r.rank == access.rank && r.viewer == access.viewer
	if !same { return error(unavailable) }
	if effective_id == '' { return EffectiveThing{} }
	rank := roomroles.ranks.index(current.on_item(access.viewer, place.at, effective_id)!.role)
	if !contracts.creation_read(current.available_item(place.at, effective_id), rank, same, active.host.signed_worker(w.actor), thing_cancelled(ctx)) {
		return error(unavailable)
	}
	return EffectiveThing{effective_id, str_field(current.row('thing/' + effective_id)!, 'name')}
}

// This handle names the holder. The caller cannot provide a maker, raw
// grants, an action workspace or a precomputed authorization in the input.
pub fn (w HeldWorkspace) make_through(kind string, name string, input string, ctx context.Context) !string {
	if workspace_maker(kind) { return error('forbidden/notGiven') }
	return w.create_as_holder(kind, name, input, false, '', ctx)!
}

fn (w HeldWorkspace) create_as_holder(kind string, name string, input string, workspace bool, receipt string, ctx context.Context) !string {
	method := if workspace { 'makeWorkspace' } else { 'makeThing' }
	raw := encode(json2.Any({
		'kind':  json2.Any(kind)
		'name':  name
		'input': thing_args(input)!
	}))
	return thing_json(w.edit_with_receipt(method, raw, receipt, ctx)!)!.str()
}

fn agent_kind(name string) string {
	return name.replace('.', '__').replace('-', '_')
}

// The agent learns the public declaration, never a person's role row
// or the identity of an existing holder of an override.
fn (v &PeopleView) agent_refusal(at string, r WorkspaceReader, name string, private_refused bool) IError {
	public_name := agent_kind(name)
	prefix := 'you may not make ' + public_name
	limit := v.make_limit(name)
	if limit.code != 0 {
		why := ['', "the policy blocks this kind whole (its restriction can't be applied as written)",
			"the policy doesn't allow making it",
			'the policy only allows what its files list (they make those themselves)',
			'the policy sets it: change it in the policy, not here'][limit.code]
		layer := match limit.by {
			'admin' { 'device policy' }
			'organization' { "the organization's policy" }
			else { 'pi.json' }
		}
		return error(prefix + ': ' + why + ' (' + layer + ')')
	}
	message := prefix + ' in ' + at + ': '
	if private_refused {
		return error(message + 'making it Private needs Admin there (agents; ' + elevation_help + ')')
	}
	k := fixture_maker(name)
	if k.workspace {
		here := v.row_kind(at)
		if !v.maker_installed(here) {
			return error(message + at + "'s kind " + agent_kind(here) + ' is not installed: it holds no workspaces')
		}
		if !v.holds_children(here) {
			return error(message + at + ' is a ' + here.all_after_last('.') + ', which holds no workspaces')
		}
	}
	if k.audience == 0 || !v.maker_installed(name) {
		return error(message + 'only its plugin makes it')
	}
	if k.audience == 2 { return error(message + 'people only: ask a person') }
	fix := if r.right(6) { '' } else { '; ' + elevation_help }
	one := if k.single {
		'; if one lives there already, change that one (find it with pi__things__workspace__things; api("' + public_name + '") lists its tools)'
	} else {
		''
	}
	return error(message + 'making it needs ' + roomroles.ranks[k.agents].capitalize() + ' there (agents' + fix + ')' + one)
}

pub fn (w HeldWorkspace) make_as_agents(workspace string, kind string, name string, input string, ctx context.Context) !string {
	return w.agent_make(workspace, kind, name, input, '', ctx)!
}

fn (w HeldWorkspace) agent_make(workspace string, kind string, name string, input string, receipt string, ctx context.Context) !string {
	if !make_kind_name(kind) || (workspace_maker(kind) && workspace == '') {
		return error('invalid/makeTarget')
	}
	place := w.agent_place(workspace, ctx)!
	v, r, _, _ := place.read_workspace(ctx) or { return absent_place(place.at) }
	if !v.creation_input(place.at, r).permits(kind, workspace_maker(kind)) {
		return v.agent_refusal(place.at, r, kind, false)
	}
	return place.create_as_holder(kind, name, input, workspace_maker(kind), receipt, ctx) or {
		if err.msg() !in ['forbidden/notGiven', 'forbidden/makePrivateNeedsAdmin'] { return err }
		current, access, _, _ := place.read_workspace(ctx) or { return absent_place(place.at) }
		return current.agent_refusal(place.at, access, kind, err.msg() == 'forbidden/makePrivateNeedsAdmin')
	}
}

// Strict arguments for the optional Places worker tool.
pub fn (w HeldWorkspace) make_place(raw string, ctx context.Context) !string {
	return w.place_call('', raw, ctx)!
}

fn (w HeldWorkspace) place_call(receipt string, raw string, ctx context.Context) !string {
	args := thing_args(raw)!
	if args.len != 2 + int('private' in args) || !label(str_field(args, 'workspace'))
		|| !directory_name(str_field(args, 'name')) || ('private' in args && field(args, 'private') !is bool) {
		return error('invalid/args')
	}
	mut options := map[string]json2.Any{}
	if x := args['private'] { options['private'] = x }
	id := w.agent_make(str_field(args, 'workspace'), 'pi.test-places.place', str_field(args, 'name'), encode(json2.Any(options)), receipt, ctx)!
	return encode(json2.Any({
		'workspace': json2.Any(id)
	}))
}

// The host issues a tool receipt. Its binding and the new child commit
// together. A restarted worker rechecks access before returning the ID.
pub fn (w HeldWorkspace) places_plugin(ctx context.Context) !Plugin {
	w.agent_place('', ctx)!
	v, _, _, _ := w.read_workspace(ctx)!
	if !v.config.places { return error(unavailable) }
	return Plugin{
		name:  'pi.test-places'
		tools: [Tool{
			name:        'make'
			sequential:  true
			replay_safe: true
			accept:      place_accept
			execute:     fn [w, ctx] (id string, input json2.Any) !json2.Any {
				if !thing_text(id) { return error(unavailable) }
				return {
					'text': json2.Any(w.place_call(id, encode(input), ctx)!)
				}
			}
		}]
	}
}
