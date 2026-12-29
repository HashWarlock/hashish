module testing

import hashish.internal.model
import hashish.internal.roomenv
import os
import time

// Bind this adapter only to a host-owned, serialized test mount. Each
// operation needs a positive lease generation from the machine owner.
pub struct SessionMount {
pub:
	parent  string
	product string
	machine string
	root    string
	permit  fn (SessionPlacement) int @[required]
}

pub fn (m SessionMount) place(p SessionPlacement) !PlacedFolder {
	if p.query.machine != m.machine || p.query.parent != m.parent || !model.valid_uuid(p.session)
		|| (p.scratch && p.typed != '') || (!p.scratch && !os.is_abs_path(p.typed)) {
		return error(unavailable)
	}
	generation := m.permit(p)
	if generation < 1 { return error(unavailable) }
	actor := p.query.actor
	base := roomenv.Selection{
		machine: m.machine
		principal: model.sha([m.parent, actor.kind, actor.id, actor.sign_in].join('\x00'))
		product: m.product
		room: p.session
		root: m.root
	}
	check := fn [p, m, generation] (req roomenv.Request) roomenv.Grant {
		return roomenv.Grant{
			member: req.room == p.session
			live: m.permit(p) == generation
			machine: req.machine == m.machine
			work: true
			approved: req.action in ['select', 'resolve', 'describe']
				|| (p.scratch && req.action == 'mkdir' && req.path == 'scratch/' + p.session)
			generation: generation
			expires_ms: time.now().unix_milli() + 60000
		}
	}
	root := roomenv.select_machine(base, check) or { return error(unavailable) }
	folder := if p.scratch {
		path := 'scratch/' + p.session
		root.create_dir(path) or { return error(unavailable) }
		path
	} else {
		roomenv.project_folder(base, p.typed) or { return error(unavailable) }
	}
	placed_env := roomenv.select_machine(roomenv.Selection{ ...base, folder: folder }, check) or {
		return error(unavailable)
	}
	canonical := placed_env.canonical('.') or { return error(unavailable) }
	identity := placed_env.placement() or { return error(unavailable) }
	return PlacedFolder{canonical, fn [root, placed_env, identity] () bool {
		root.placement() or { return false }
		current := placed_env.placement() or { return false }
		return identity == current
	}}
}
