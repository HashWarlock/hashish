module mcpclient

import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.model
import json2
import net.urllib
import time

const oauth_form = 'application/x-www-form-urlencoded'

fn oauth_atom(text string, limit int) bool {
	return text.len > 0 && text.len <= limit && text.bytes().all(it >= 33 && it <= 126)
}

fn register_client(answer OAuthReply, redirect string) !string {
	data := answer.data
	client := model.str_field(data, 'client_id')
	dest := model.field(data, 'redirect_uris').as_array()
	exact := dest.len == 1 && listed(data, 'redirect_uris', redirect)
	public_client := model.str_field(data, 'token_endpoint_auth_method') == 'none'
	if 'error' in data || !contracts.mcp_oauth_registered(answer.status, oauth_atom(client, 512)
		&& !client.contains('|'), exact, public_client, 'client_secret' in data) {
		return error(refused)
	}
	return client
}

fn (g ManagedGrant) register(resource string, redirect string, live fn () bool) !string {
	data := json2.encode({
		'client_name': json2.Any('Vroom')
		'redirect_uris': [json2.Any(redirect)]
		'response_types': [json2.Any('code')]
		'grant_types': [json2.Any('authorization_code'), json2.Any('refresh_token')]
		'token_endpoint_auth_method': 'none'
	})
	reply := g.document(resource, g.provider.registration, 'application/json', data, live)!
	return register_client(reply, redirect)!
}

// A public client's id must survive a restart along with its rotating
// refresh token. Both are committed to the same isolated keystore slot.
// Nothing after the first delimiter is interpreted as client metadata.
fn returned_tokens(data map[string]json2.Any, client string, previous string, scope string, now i64) !FileTokens {
	access := model.str_field(data, 'access_token')
	if 'error' in data || now <= 0 || now > max_i64 - 31536000 || !oauth_atom(access, 2048)
		|| model.str_field(data, 'token_type').to_lower_ascii() != 'bearer'
		|| ('scope' in data && (model.field(data, 'scope') !is string || model.str_field(data, 'scope') != scope)) {
		return error(refused)
	}
	mut expires := i64(0)
	if 'expires_in' in data {
		n := model.field(data, 'expires_in')
		if n is string || n.str().len > 8 || n.str() != n.i64().str()
			|| n.i64() <= 0 || n.i64() > 31536000 { return error(refused) }
		expires = now + n.i64()
	}
	mut refresh := previous
	if 'refresh_token' in data {
		refresh = model.str_field(data, 'refresh_token')
		if !oauth_atom(refresh, 7679) { return error(refused) }
	}
	return FileTokens{access, if refresh == '' { '' } else { client + '|' + refresh }, expires}
}

fn (g ManagedGrant) redeem(resource string, client string, fields string, previous string, live fn () bool) !FileTokens {
	body := fields + '&client_id=' + urllib.query_escape(client) + '&resource=' + urllib.query_escape(resource)
	reply := g.document(resource, g.provider.token, oauth_form, body, live)!
	invalid := model.str_field(reply.data, 'error') == 'invalid_grant'
		&& 'access_token' !in reply.data && 'refresh_token' !in reply.data
	tokens := returned_tokens(reply.data, client, previous, g.provider.scope, time.now().unix()) or { FileTokens{} }
	match contracts.mcp_oauth_selection(live(), previous != '', reply.status, invalid, tokens.access != '') {
		1 { return tokens }
		2 { return FileTokens{} }
		else { return error(refused) }
	}
}

fn (l FileLogin) still_selected(access LoginAccess, stamp string, editing bool) bool {
	if !l.current(access, editing) { return false }
	record := l.store.read(false) or { return false }
	return record.revision == stamp && l.current(access, editing)
}

fn (l FileLogin) renew_managed(g ManagedGrant, access LoginAccess, record keystore.McpRecord) ! {
	client, refresh := record.tokens.refresh.split_once('|') or { return error(refused) }
	if !oauth_atom(client, 512) || !oauth_atom(refresh, 7679) { return error(refused) }
	expiry := time.now().unix() + 60
	stamp := record.revision
	live := fn [l, access, stamp, expiry] () bool {
		return contracts.mcp_oauth_active(l.still_selected(access, stamp, false), true, false,
			time.now().unix(), expiry)
	}
	grant := 'grant_type=refresh_token&refresh_token=' + urllib.query_escape(refresh)
	next := g.redeem(l.url, client, grant, refresh, live)!
	l.select_grant(access, stamp, next, next.access == '', false, fn [expiry] () bool {
		return time.now().unix() < expiry
	})!
}
