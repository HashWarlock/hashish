module testing

import hashish.internal.model { field, str_field }
import json2

fn parse_workspace_intent(actor Actor, at string, method string, args map[string]json2.Any) !WorkspaceIntent {
	if method in ['makeThing', 'makeWorkspace'] && ('key' in args || 'prepared' in args || 'fixed' in args || 'by' in args || 'caller' in args) {
		return error('invalid/args')
	}
	keys := match method {
		'makeThing', 'makeWorkspace' { ['kind', 'name', 'input'] }
		'setRole' { ['party', 'role'] }
		'unsetRole' { ['party'] }
		'makeGroup', 'setName' { ['name'] }
		'setPrivate' { ['private'] }
		'setShowsThings' { ['shown'] }
		'hideThing' { ['thing', 'shown'] }
		'removeThing' { ['thing'] }
		'moveThing' { ['thing', 'from'] }
		'moveWorkspace' { ['workspace', 'to'] }
		'renameThing' { ['thing', 'name'] }
		'setView' { ['thing', 'view'] }
		'archiveWorkspace' { ['workspace', 'archived'] }
		'removeWorkspace' { ['workspace'] }
		else { return error(unavailable) }
	}
	grant := 'party' in keys
	optional := grant && 'thing' in args
	if args.len != keys.len + int(optional) || !keys.all(it in args) {
		return error(unavailable)
	}
	party := if grant { thing_key(field(args, 'party'), true)! } else { '' }
	item := if 'workspace' in keys {
		str_field(args, 'workspace')
	} else {
		str_field(args, 'thing')
	}
	if (optional || 'thing' in keys || 'workspace' in keys) && !label(item) {
		return error(unavailable)
	}
	if method == 'archiveWorkspace' && field(args, 'archived') !is bool {
		return error(unavailable)
	}
	if method in ['makeWorkspace', 'makeThing'] {
		options := field(args, 'input')
		if !directory_name(str_field(args, 'name')) || options !is map[string]json2.Any || (str_field(args, 'kind') == 'test.extra' && options.as_map().len != 0) {
			return error(unavailable)
		}
	}
	kind := str_field(args, 'kind')
	mut closed := false
	if method == 'makeWorkspace' {
		options := field(args, 'input').as_map()
		closed = field(options, 'private') == json2.Any(true)
			|| (kind == 'test.session' && field(options, 'shared') == json2.Any(false))
	}
	to := str_field(args, 'to')
	if method == 'moveWorkspace' && !label(to) { return error(unavailable) }
	return WorkspaceIntent{actor, at, method, item, str_field(args, 'from'), to, party, closed, field(args, 'archived') == json2.Any(true), kind}
}

fn (mut v PeopleView) edit_workspace(q WorkspaceIntent, args map[string]json2.Any) !json2.Any {
	mut input := args.clone()
	input['workspace'] = q.at
	server := Actor{ kind: 'server' }
	match q.method {
		'makeWorkspace', 'makeThing' {
			input['by'] = if q.actor.kind == 'worker' {
				json2.Any({
					'kind':    json2.Any('agent')
					'session': q.actor.id
				})
			} else {
				directory_party(q.actor.id)
			}
			if q.method == 'makeWorkspace' { return v.make_workspace(input)! }
			return v.make_item(input)!
		}
		'setRole', 'unsetRole' {
			if q.method == 'setRole' {
				input['source'] = json2.Any({
					'kind': json2.Any('manual')
				})
				input['by'] = if q.actor.kind == 'worker' {
					json2.Any({
						'kind':    json2.Any('agent')
						'session': q.actor.id
					})
				} else {
					directory_party(q.actor.id)
				}
			}
			v.write_role(q.method, input, server)!
		}
		'makeGroup' { return v.change('makeWorkspaceGroup', input, server)! }
		'setPrivate' { v.set_private(input)! }
		'setName' { v.rename_workspace(input)! }
		'renameThing' { v.item_edit('rename', args)! }
		'setView' { v.set_item_view(q.item, field(args, 'view'))! }
		'moveWorkspace' {
			input['workspace'] = q.item
			input['parent'] = q.at
			return v.move_workspace(input, false)!
		}
		'removeWorkspace', 'archiveWorkspace' {
			input['workspace'] = q.item
			input['parent'] = q.at
			if q.method == 'archiveWorkspace' { return v.set_archived(input)! }
			v.remove_branch(input, false)!
		}
		'moveThing' { v.item_edit('move', input)! }
		'removeThing' { v.item_operation('remove', input)! }
		'hideThing' {
			v.item_switch('setSwitch', {
				'workspace': json2.Any(q.at)
				'item':      json2.Any({
					'kind':  json2.Any('thing')
					'thing': q.item
				})
				'shown':     field(args, 'shown')
			})!
		}
		'setShowsThings' {
			v.item_switch('setDefaults', {
				'workspace':   json2.Any(q.at)
				'showsThings': field(args, 'shown')
			})!
		}
		else { return error(unavailable) }
	}
	return json2.Any(json2.null)
}

fn (mut v PeopleView) set_item_view(id string, view json2.Any) ! {
	mut row := v.row('thing/' + id)!.clone()
	if view == json2.Any(json2.null) || view == json2.Any('') {
		row.delete('view')
	} else {
		validate_item_view(view)!
		row['view'] = view
	}
	v.docs['thing/' + id] = json2.Any(row)
}

fn validate_item_view(view json2.Any) ! {
	if view !is string || !thing_text(view) { return error(unavailable) }
	mut units := 0
	for c in view.str().runes() {
		units += if c > 0xffff { 2 } else { 1 }
		if units > 256 { return error(unavailable) }
	}
}
