module contracts

fn mcp_challenge_bounded(n int, present bool) bool
	ensures
		result
{
	return (mcp_challenge_edit(n, present, true) != 2 || n < 64)
		&& mcp_challenge_edit(64, false, true) == 3
		&& mcp_challenge_edit(64, true, true) == 1
		&& mcp_challenge_edit(n, present, false) == 0
}

fn mcp_no_authority_from_challenge(tls bool, same bool, local bool) bool
	ensures
		result
{
	return !mcp_oauth_destination(false, true, tls, local, same)
		&& !mcp_oauth_destination(true, true, false, local, false)
		&& !mcp_oauth_destination(true, false, tls, local, same)
}

fn mcp_no_issuer_substitution(valid bool, match_resource bool, routes bool) bool
	ensures
		result
{
	return !mcp_oauth_discovery(match_resource, false, routes, true, true, true)
		&& !mcp_oauth_discovery(match_resource, valid, false, true, true, true)
		&& !mcp_oauth_discovery(match_resource, valid, routes, true, false, true)
}

fn mcp_no_redirect_substitution(status int, same bool, key bool) bool
	ensures
		result
{
	return !mcp_oauth_registered(status, true, false, true, key)
		&& !mcp_oauth_registered(status, true, same, true, true)
		&& !mcp_oauth_registered(400, true, same, true, false)
}

fn mcp_reject_late_callback(now i64, until i64, issuer bool) bool
	ensures
		result
{
	cancelled := mcp_oauth_active(true, true, true, now, until)
	revoked := mcp_oauth_active(true, false, false, now, until)
	return !mcp_oauth_callback(cancelled, true, true, true, issuer, false)
		&& !mcp_oauth_callback(revoked, true, true, true, issuer, false)
		&& !mcp_oauth_active(true, true, false, until, until)
}

fn mcp_bind_issuer(required bool, present bool) bool
	ensures
		result
{
	return !mcp_oauth_callback(true, false, true, present, true, required)
		&& !mcp_oauth_callback(true, true, true, true, false, required)
		&& !mcp_oauth_callback(true, true, true, false, true, true)
		&& mcp_oauth_callback(true, true, true, true, true, required)
}

fn mcp_never_replace_later_grant(now i64, until i64, refresh bool, status int, bad bool, valid bool) bool
	ensures
		result
{
	active := mcp_oauth_active(false, true, false, now, until)
	return mcp_oauth_selection(active, refresh, status, bad, valid) == 0
}

fn mcp_keep_during_outage(status int, invalid bool) bool
	ensures
		result
{
	return (status == 400 || mcp_oauth_selection(true, true, status, invalid, false) == 0)
		&& mcp_oauth_selection(true, false, 400, invalid, false) == 0
		&& mcp_oauth_selection(true, true, 400, true, false) == 2
		&& mcp_oauth_selection(true, true, 200, false, true) == 1
}
