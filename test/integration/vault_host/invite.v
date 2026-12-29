module main

import context
import crypto.sha256
import hashish.internal.keystore
import hashish.testing
import os
import rand

// Run only inside the isolated vault fixture, with a new, temporary
// account. The caller sees a fixed result, never the link or key.
fn invite_round_trip() !string {
	vault := keystore.system_vault(os.args[1], sha256.hexhash(rand.uuid_v4()))!
	fp := vault.provision('links')!
	defer { vault.retire('links', fp) or { panic('Test key cleanup failed') } }
	ctx := context.background()
	plugin := testing.people_plugin(testing.PeopleConfig{
		user:       'Ann'
		workspaces: ['billing']
		invite_key: fn [vault, fp] () ![]u8 {
			return vault.load('links', fp)!
		}
	})!
	first := testing.test_server(testing.Options{ plugins: [plugin] })!
	defer { first.close() or {} }
	store := first.things_store(ctx)!
	owner := store.owner(ctx)!
	signin := 'Bearer ' + first.token('person', owner.person)!
	link := store.invite(signin, 'billing', testing.InviteOffer{ role: 'viewer' }, ctx)!
	if !link.url.starts_with(testing.invite_path + link.invite + '.') {
		return error('Unexpected path')
	}
	first.crash()!
	next := first.restart()!
	defer { next.close() or {} }
	reopened := next.things_store(ctx)!
	if _ := reopened.invite_link(signin, 'billing', link.invite, ctx) {
		return error('Old sign-in still active')
	}
	fresh := 'Bearer ' + next.token('person', owner.person)!
	if reopened.invite_link(fresh, 'billing', link.invite, ctx)! != link.url {
		return error('Copy failed')
	}
	reopened.revoke_invite(fresh, 'billing', link.invite, false, ctx)!
	if reopened.invite_link(fresh, 'billing', link.invite, ctx)! != '' {
		return error('Revoke failed')
	}
	return 'ok'
}
