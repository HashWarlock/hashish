module testing

import context
import crypto.hmac
import crypto.rand as csrand
import crypto.sha256
import crypto.subtle
import hashish.internal.contracts
import hashish.internal.model { encode, field, sha, str_field }
import json2

// Only the fixture sign-in provider handles this fragment. Never log it.
pub const invite_path = '/_pi-roam/invite/#'

pub struct InviteOffer {
pub:
	role      string
	target    string
	group     string
	note      string
	uses      i64 = 1
	unlimited bool
	expires   i64 = 604800000
}

pub struct InvitePath {
pub:
	invite string
	url    string
}

// A signed-in workspace Admin can invite a person. The application
// supplies the authenticated actor, never the note or client input.
pub fn (t TestThings) invite(header string, workspace string, offer InviteOffer, ctx context.Context) !InvitePath {
	return t.offer_invite(t.people_identity(header)!, workspace, offer, ctx)!
}

fn (t TestThings) offer_invite(actor Actor, workspace string, offer InviteOffer, ctx context.Context) !InvitePath {
	mut request := {
		'workspace': json2.Any(workspace)
		'role':      offer.role
		'expires':   offer.expires
		'uses':      offer.uses
	}
	if offer.unlimited {
		if offer.uses != 1 { return error(unavailable) }
		request['uses'] = 'unlimited'
	}
	if offer.target != '' { request['target'] = offer.target }
	if offer.group != '' { request['group'] = offer.group }
	if offer.note != '' { request['note'] = offer.note }
	row := thing_args(t.people_as(actor, 'createInvite', encode(request), ctx)!)!
	return InvitePath{str_field(row, 'invite'), invite_path + str_field(row, 'link')}
}

// An empty answer means the invitation cannot be copied. A lost
// permission or unavailable key store fails the request.
pub fn (t TestThings) invite_link(header string, workspace string, invite string, ctx context.Context) !string {
	raw := t.people_call(header, 'inviteLink', encode({
		'workspace': json2.Any(workspace)
		'invite':    invite
	}), ctx)!
	if raw == 'null' { return '' }
	return invite_path + json2.decode[string](raw, strict: true)!
}

pub fn (t TestThings) revoke_invite(header string, workspace string, invite string, remove_people bool, ctx context.Context) ! {
	host := Host{ instance: t.instance }
	actor := host.authenticate(header) or { return error(unavailable) }
	raw := t.people_as(actor, 'revokeInvite', encode({
		'workspace':    json2.Any(workspace)
		'invite':       invite
		'removePeople': remove_people
	}), ctx)!
	if raw != 'null' { return error(unavailable) }
}

// Use the sign-in's own person. Only the trusted fixture provider can
// name another person, create a newcomer or complete a sign-in.
pub fn (t TestThings) join_invite(header string, link string, ctx context.Context) !string {
	return t.people_call(header, 'redeemInvite', encode({
		'link': json2.Any(link)
	}), ctx)!
}

// The vault callback returns a new buffer for each use. One domain-separated
// key per host is sufficient for re-copy. Chord only retains a verifier.
// Hosts without a vault issue a fresh secret that cannot be copied again.
fn (v &PeopleView) invite_secret(id string, copyable bool) !string {
	if !copyable {
		mut token := csrand.bytes(32)!
		defer { subtle.secure_zero(mut token) }
		return token.hex()
	}
	load_key := v.config.invite_key or { return error(unavailable) }
	mut key := load_key() or { return error(unavailable) }
	defer { subtle.secure_zero(mut key) }
	if key.len != 32 { return error(unavailable) }
	msg := 'hashish/testing/invite/v1/' + v.machine + '/' + id
	mut token := hmac.new(key, msg.bytes(), sha256.sum, sha256.block_size)
	defer { subtle.secure_zero(mut token) }
	return token.hex()
}

fn invite_proof(id string, secret string, verifier string) bool {
	return secret.len == 64 && subtle.constant_time_compare(sha(id + '.' + secret).bytes(), verifier.bytes()) == 1
}

fn (v &PeopleView) show_link(args map[string]json2.Any, actor Actor) !json2.Any {
	id := str_field(args, 'invite')
	at := str_field(args, 'workspace')
	if args.len != 2 || !v.live_place(at) || !thing_text(id) { return error(unavailable) }
	if actor.kind != 'server' && !v.workspace_admin(v.projection(actor)!, at)! {
		return error(unavailable)
	}
	doc := v.docs['invite/' + id] or { return json2.Any(json2.null) }
	row := doc.as_map()
	current := v.now >= people_time(field(row, 'created'))! && v.now < people_time(field(row, 'expires'))!
	if !contracts.link_visible(at == str_field(row, 'workspace'), field(row, 'copyable') == json2.Any(true),
		str_field(row, 'pending') != '', current, people_time(field(row, 'used'))!, people_time(field(row, 'limit'))!) {
		return json2.Any(json2.null)
	}
	group := str_field(row, 'group')
	target := str_field(row, 'target')
	if !v.may_issue(actor, at, group, target)! { return error(unavailable) }
	secret := v.invite_secret(id, true)!
	if !invite_proof(id, secret, str_field(row, 'hash')) { return error(unavailable) }
	// The keyring can block while time-limited Share authority expires.
	now := v.config.clock()!
	turn := PeopleView{ config: v.config, now: now, docs: v.docs }
	if !contracts.link_turn(v.now, now, people_time(field(row, 'expires'))!, true, true, turn.may_issue(actor, at, group, target)!) {
		return error(unavailable)
	}
	return json2.Any(id + '.' + secret)
}
