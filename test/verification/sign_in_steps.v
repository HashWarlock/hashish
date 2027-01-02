module contracts

fn sign_in_step_no_page(kind int, local bool, secure bool) bool
	ensures
		result
{
	return !sign_in_redirect(kind, false, true, local, secure, true)
}

fn sign_in_step_local() bool
	ensures
		result
{
	return sign_in_redirect(1, true, true, true, false, true)
		&& !sign_in_redirect(1, true, true, true, false, false)
		&& !sign_in_redirect(1, true, true, false, true, true)
}

fn sign_in_step_remote() bool
	ensures
		result
{
	return sign_in_redirect(2, true, true, false, true, true)
		&& !sign_in_redirect(2, true, true, false, false, true)
		&& !sign_in_redirect(2, true, false, true, false, true)
		&& !sign_in_redirect(0, true, true, true, true, true)
}

fn sign_in_step_cancel(used bool, denied bool) bool
	ensures
		result
{
	return sign_in_answer(used, true, denied, !denied) == 0
}

fn sign_in_step_denial() bool
	ensures
		result
{
	return sign_in_answer(false, false, true, false) == 1
		&& sign_in_answer(false, false, true, true) == 0
}

fn sign_in_step_return() bool
	ensures
		result
{
	outcome := oauth_claim(oauth_response(true, true, true, true, true, true, false, true), true, true, true, true)
	return sign_in_answer(false, false, outcome == 1, outcome == 2) == 2
		&& sign_in_answer(true, false, false, true) == 0
}

fn sign_in_step_unreachable() bool
	ensures
		result
{
	reaches := sign_in_reachable(true, true, false, false, true)
	prompt := sign_in_prompt(true, true, true, false, !reaches)
	return prompt == 1 && !sign_in_help(true, true, false, prompt == 2, 0)
}

fn sign_in_step_alternate() bool
	ensures
		result
{
	return sign_in_prompt(true, true, true, true, false) == 1
		&& !sign_in_help(true, true, true, true, 1)
}

fn sign_in_step_help() bool
	ensures
		result
{
	reaches := sign_in_reachable(true, true, false, true, true)
	prompt := sign_in_prompt(true, true, true, false, !reaches)
	return prompt == 2 && sign_in_help(true, true, false, prompt == 2, 0)
}

fn sign_in_step_timeout() bool
	ensures
		result
{
	return !sign_in_live(true, true, 4, 4, 5, 600005, false)
		&& sign_in_live(true, true, 4, 4, 5, 900004, true)
		&& !sign_in_live(true, true, 4, 4, 5, 900005, true)
		&& !sign_in_live(true, true, 4, 4, 5, 4, true)
}

fn sign_in_step_wrong_person(bound bool) bool
	ensures
		result
{
	return !sign_in_adopt(true, true, false, true, true, bound, bound, true, true, true)
}

fn sign_in_step_wrong_target() bool
	ensures
		result
{
	return !sign_in_adopt(true, true, true, true, true, true, true, false, true, true)
		&& !sign_in_adopt(true, true, true, true, true, true, true, true, false, true)
}

fn sign_in_step_wrong_mode(bound bool) bool
	ensures
		result
{
	return !sign_in_adopt(true, true, true, true, true, bound, !bound, true, true, true)
}

fn sign_in_step_revoked() bool
	ensures
		result
{
	live := sign_in_live(true, true, 1, 2, 1, 10, true)
	return sign_in_save(2, true, live, true, 512, true) == 0
		&& sign_in_save(0, true, true, true, 512, false) == 0
}

fn sign_in_step_oversize() bool
	ensures
		result
{
	return sign_in_save(1, true, true, true, 65537, false) == 0
		&& sign_in_save(1, true, true, true, 65536, false) == 2
}

fn sign_in_step_accepted() bool
	ensures
		result
{
	approved := sign_in_adopt(true, true, true, true, true, true, true, true, true, true)
	spent := sign_in_save(0, false, approved, false, 0, false)
	store := sign_in_save(1, spent == 1, true, true, 324, false)
	release := sign_in_save(2, spent == 1, true, true, 324, store == 2)
	return spent == 1 && store == 2 && release == 3
}

fn sign_in_step_exchange_wrong_issuer(length int) bool
	ensures
		result
{
	return !sign_in_exchange(true, true, true, false, length)
		&& !sign_in_exchange(false, true, true, true, length)
		&& !sign_in_exchange(true, false, true, true, length)
		&& !sign_in_exchange(true, true, false, true, length)
}

fn sign_in_step_radius_skew() bool
	ensures
		result
{
	return sign_in_exchange(true, true, true, true, 64)
		&& !sign_in_tokens(200, true, true, true, 60)
		&& sign_in_tokens(200, true, true, true, 61)
		&& !sign_in_tokens(302, true, true, true, 3600)
		&& !sign_in_tokens(200, true, false, true, 3600)
}
