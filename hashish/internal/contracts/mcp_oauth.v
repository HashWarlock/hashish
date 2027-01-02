module contracts

// Pi MCP file-credentials and sign-in-flow (MIT, docs/vroom/PI-LICENSE).
// Reject overflow and an invalid size. 1 replace, 2 append, 3 evict oldest.
pub fn mcp_challenge_edit(count int, present bool, valid bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!valid || count < 0 || count > 64 || (count == 0 && present))
		(result == 1) == (valid && present && count > 0 && count <= 64)
		(result == 2) == (valid && !present && count >= 0 && count < 64)
		(result == 3) == (valid && !present && count == 64)
{
	if !valid || count < 0 || count > 64 || (present && count == 0) { return 0 }
	if present { return 1 }
	return if count < 64 { 2 } else { 3 }
}

// An exact endpoint must be present in the native registration. Plain
// HTTP is confined to the same explicitly approved loopback listener.
pub fn mcp_oauth_destination(approved bool, canonical bool, tls bool, local bool, same bool) bool
	ensures
		result == (approved && canonical && (tls || (local && same)))
		!result || approved
		!result || tls || (local && same)
{
	if !approved || !canonical { return false }
	return tls || (local && same)
}

// The issuer document must agree with the protected resource, issuer,
// and reviewed endpoints. Dynamic registration is for public PKCE clients.
pub fn mcp_oauth_discovery(resource bool, issuer bool, routes bool, code bool, s256 bool, public_client bool) bool
	ensures
		result == (resource && issuer && routes && code && s256 && public_client)
		!result || (issuer && resource && routes)
		!result || (s256 && public_client && code)
{
	return resource && issuer && routes && code && s256 && public_client
}

// A browser/paste attempt remains attached to its initial revision.
// Rotate a refresh token only under the same active machine grant.
pub fn mcp_oauth_active(same bool, grant bool, cancelled bool, now i64, until i64) bool
	ensures
		result == (same && grant && !cancelled && now > 0 && now < until)
		!result || (same && grant && !cancelled)
		!result || until > now
{
	if !same || !grant || cancelled { return false }
	return now > 0 && now < until
}

pub fn mcp_oauth_callback(active bool, state bool, code bool, issuer_present bool, issuer_matches bool, issuer_required bool) bool
	ensures
		result == (active && state && code && ((issuer_present && issuer_matches) || (!issuer_present && !issuer_required)))
		!result || (active && state && code)
		!result || !issuer_present || issuer_matches
		!issuer_required || !result || (issuer_present && issuer_matches)
{
	if !active || !state || !code { return false }
	return if issuer_present { issuer_matches } else { !issuer_required }
}

// Only a refusal of a refresh grant clears the selected credential.
// Ambiguous transport failures and malformed replies preserve the slot.
// 0 keep and fail, 1 select, 2 retire.
pub fn mcp_oauth_selection(active bool, renewal bool, status int, invalid_grant bool, valid bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (active && status == 200 && !invalid_grant && valid)
		(result == 2) == (active && renewal && status == 400 && invalid_grant && !valid)
		!active || renewal || result != 2
		result == 0 || active
{
	if !active { return 0 }
	if status == 200 && valid && !invalid_grant { return 1 }
	if status == 400 && renewal && invalid_grant && !valid { return 2 }
	return 0
}

// Select only the URI the host submitted. HTTPS registration failure
// never authorizes an implicit change to another return address.
pub fn mcp_oauth_registered(status int, client bool, redirect bool, public_client bool, secret bool) bool
	ensures
		result == (status == 201 && client && redirect && public_client && !secret)
		!result || (redirect && public_client && !secret)
{
	return status == 201 && client && redirect && public_client && !secret
}
