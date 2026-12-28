module engine

import crypto.subtle
import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.model { str_field, string_list }
import hashish.internal.roombackup
import json2

fn (h Harness) permits_backup(host Host, action string, access UserAccess) bool {
	skills := h.map_skills(host.actor, access.workflow_only)
	return contracts.backup_access(action, host.user in string_list(h.registry, 'owners'),
		!access.workflow_only, 'map.view' in skills, 'vroom.read' in skills, 'vroom.write' in skills)
}

fn radius_account() !roombackup.Radius {
	account := keystore.integration('vroom-radius')!
	return roombackup.Radius{
		gateway: account['HASHISH_RADIUS_GATEWAY']!
		server:  account['HASHISH_RADIUS_SERVER_ID']!
		token:   account['HASHISH_RADIUS_TOKEN']!
	}
}

// Only signed-in CLI commands reach this path. Nothing in the backup can
// nominate a new owner, authorize writes or select another product.
fn (h Harness) workspace_copy(host Host, op Operation, access UserAccess) !json2.Any {
	if !h.permits_backup(host, op.action, access) {
		return error('Workspace backup requires direct product owner access')
	}
	secret := keystore.integration('vroom-backup')!['HASHISH_VROOM_BACKUP_KEY']!
	target := str_field(op.request, 'folder')
	scope := roombackup.Scope{
		product:  h.broker.product_id
		user:     host.user
		approval: h.broker.pin
		name:     str_field(op.request, 'name')
		radius:   if target == 'radius' { radius_account()! } else { none }
	}
	action := op.action
	guard := fn [h, host, secret, action, scope] () !roombackup.Authorization {
		current := h.recheck_access(host)!.for_principal(host.user)!
		approved := current.permits_backup(host, action, current.grants(host.user, host.actor)!)
		fresh := keystore.integration('vroom-backup')!['HASHISH_VROOM_BACKUP_KEY']!
		if remote := scope.radius {
			latest := radius_account()!
			if remote.gateway != latest.gateway || remote.server != latest.server
				|| subtle.constant_time_compare(remote.token.bytes(), latest.token.bytes()) != 1 {
				return error('Backup target changed')
			}
		}
		return roombackup.Authorization{
			approved:    approved
			identity:    host.identify()!.principal()! == host.user
			key_current: subtle.constant_time_compare(fresh.bytes(), secret.bytes()) == 1
		}
	}
	totals := if action == 'vroom.backup' {
		roombackup.backup(h.root, target, scope, secret, guard)!
	} else {
		roombackup.restore(h.root, target, scope, secret, guard)!
	}
	return {
		'action':    json2.Any(action.all_after('.'))
		'product':   scope.product
		'rooms':     totals.rooms
		'revisions': totals.revisions
		'files':     totals.files
	}
}
