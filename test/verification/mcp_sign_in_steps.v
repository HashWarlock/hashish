module contracts

fn mcp_ask_needs_challenge(can_read bool, n int) bool
	ensures
		result
{
	return !mcp_ask_sign_in(can_read, false, false, n)
		&& !mcp_ask_sign_in(can_read, true, true, n)
		&& !mcp_ask_sign_in(false, false, true, n)
		&& !mcp_ask_sign_in(true, false, true, 4001)
}

fn mcp_hide_settled(generation i64, refresh bool, pending bool) bool
	ensures
		result
{
	return mcp_form_hold(generation, false, refresh, pending) == 0
		&& mcp_form_hold(0, true, refresh, pending) == 0
		&& mcp_form_hold(generation, true, true, pending) != 2
}

fn mcp_request_grants_nothing(generation i64, open bool, grant i64) bool
	ensures
		result
{
	hold := mcp_form_hold(generation, open, false, false)
	editor := mcp_form_server(0, grant, true, true, false)
	return !mcp_form_post(true, true, true, hold, true, false, editor)
		&& mcp_form_post(true, true, true, 2, true, true, editor)
		&& !mcp_form_server(grant, grant, true, true, true)
		&& !mcp_form_server(grant, grant, true, false, false)
}

fn mcp_no_replay_or_cross_site(held int, decline bool, edit bool) bool
	ensures
		result
{
	return !mcp_form_post(true, true, false, held, true, decline, edit)
		&& !mcp_form_post(true, false, true, held, true, decline, edit)
		&& !mcp_form_post(false, true, true, held, true, decline, edit)
		&& !mcp_form_post(true, true, true, held, false, decline, edit)
}

fn mcp_wait_for_confirmation(old i64, waiting bool, pending bool) bool
	ensures
		result
{
	challenge := mcp_form_challenge(old, old, true, true)
	return mcp_form_progress(true, true, challenge, waiting, false, false, true, pending) != 2
		&& mcp_form_progress(true, true, false, true, false, false, true, pending) == 1
		&& mcp_form_progress(true, true, false, false, true, true, true, pending) == 1
}

fn mcp_rechallenge_detaches(old i64, next i64) bool
	ensures
		result
{
	same := mcp_form_challenge(old, next, true, true)
	drop := mcp_form_progress(true, true, same, false, false, false, true, false)
	return (old == next || drop == 0)
		&& mcp_form_progress(true, false, same, false, true, false, true, false) == 0
		&& mcp_form_progress(true, true, false, false, false, false, true, false) == 0
}

fn mcp_empty_ack_once(can_answer bool, pending bool) bool
	ensures
		result
{
	decision := mcp_form_progress(true, true, false, false, true, false, can_answer, pending)
	again := mcp_form_progress(decision == 1, true, false, false, true, false, true, false)
	return (decision == 2) == (can_answer && !pending) && again == 0
}

fn mcp_electorate_rechecked(rank int) bool
	ensures
		result
{
	return mcp_request_rank(2) == 0 && mcp_request_rank(3) == 3
		&& mcp_request_rank(4) == 4 && (mcp_request_rank(rank) == 0 || rank > 2)
}
