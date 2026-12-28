module auth

import hashish.internal.contracts
import hashish.internal.keystore
import json2
import time

const roster_failure = 'Radius organization directory unavailable'

pub fn valid_organization(id string) bool {
	return id.len in 1 .. 129 && id.bytes().all(it.is_alnum() || it in [`-`, `_`])
}

// Only the two fixed, same-issuer organization reads may use this session.
// Never expose a bearer or a caller-supplied URL to the directory domain.
fn (client OAuthClient) directory_list(vault SessionVault, owner string, organization string,
	list string) !map[string]json2.Any {
	saved := vault.get()!
	if !contracts.session_size_allowed(u64(saved.len), false) { return error(roster_failure) }
	session := json2.decode[OAuthSession](saved, strict: true) or { return error(roster_failure) }
	identity := client.verify(session)!
	if !contracts.roster_endpoint(oauth_origin(client.issuer)! == client.issuer,
		valid_organization(organization), list, identity.principal()! == owner, vault.get()! == saved) {
		return error(roster_failure)
	}
	response := client.request(OAuthRequest{
		url:    client.issuer + '/v1/organizations/' + organization + '/' + list
		bearer: session.token
	})!
	if response.code != 200 || vault.get()! != saved || time.now().unix() >= session.expires {
		return error(roster_failure)
	}
	return response.data
}

pub fn radius_list(owner string, organization string, list string) !map[string]json2.Any {
	client := oauth_client() or { return error(roster_failure) }
	return client.directory_list(keystore.SessionStore{}, owner, organization, list) or {
		return error(roster_failure)
	}
}
