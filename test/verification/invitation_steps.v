module contracts

fn invite_grant_step(owner bool, role bool, agent bool, recipient bool, different bool,
	direct bool, duplicate bool, count int) bool
	ensures
		!result || (owner && role && agent && recipient)
		!result || (different && direct && !duplicate && count >= 0 && count < 128)
{
	skill := invite_skill(role, agent, recipient)
	allowed := invite_authority(owner, different, direct, true, 1, skill)
	return invite_slot(allowed, duplicate, count)
}

fn invite_accept_step(created i64, now i64, matches bool, unchanged bool) bool
	ensures
		!result || (matches && unchanged && created > 0 && now >= created)
		!result || now - created < 604800000
{
	expires := invite_deadline(created)
	open := invite_open(created, expires, now, false, false)
	ok := invite_redeem(open, matches, true, true, unchanged)
	if !ok { return false }
	return invite_active(created, expires, now, false, matches)
}

fn invite_expired_step(created i64, now i64) bool
	requires
		created > 0 && created <= 9223372036249975807 && now >= created + 604800000
	ensures
		!result
{
	return invite_redeem(invite_open(created, invite_deadline(created), now, false, false),
		true, true, true, true)
}

fn invite_replay_step(created i64, first i64, second i64) bool
	ensures
		!result
{
	expires := invite_deadline(created)
	open := invite_open(created, expires, first, false, false)
	accepted := invite_redeem(open, true, true, true, true)
	again := invite_open(created, expires, second, accepted, false)
	return accepted && invite_redeem(again, true, true, true, true)
}

fn invite_withdraw_step(created i64, accepted i64, now i64) bool
	ensures
		!result
{
	removed := invite_withdraw(true, true, true, false)
	expires := invite_deadline(created)
	open := invite_open(created, expires, now, accepted > 0, removed)
	return invite_redeem(open, true, true, true, true)
		|| invite_active(created, expires, accepted, removed, true)
}

fn invite_lost_authority_step(open bool, same bool, direct bool, fresh bool) bool
	ensures
		!result
{
	issuer := invite_authority(false, true, true, true, 1, true)
	return invite_redeem(open, same, direct, issuer, fresh)
}

fn invite_wrong_recipient_step(open bool, issuer bool, fresh bool) bool
	ensures
		!result
{
	return invite_redeem(open, false, true, issuer, fresh)
}
