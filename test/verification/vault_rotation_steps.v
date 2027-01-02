module contracts

fn vault_target_is_unreadable(verified bool) bool
	ensures
		!result
{
	pending := vault_advance(0, 1, true, false, false, false)
	stage := if verified { vault_advance(pending, 2, false, true, true, false) } else { pending }
	role := vault_role(stage, false, true)
	return vault_move(role, true, true) != 0
}

fn vault_switch_requires_verification(same bool, fresh bool) bool
	ensures
		result == (same && fresh)
{
	pending := vault_advance(0, 1, true, false, false, false)
	verified := vault_advance(pending, 2, false, same, fresh, false)
	return vault_advance(verified, 3, false, false, false, false) == 3
}

fn vault_source_access(swept bool, authenticated bool, grant i64, current i64) bool
	ensures
		result == (!swept && authenticated && grant > 0 && grant == current)
{
	switched := vault_advance(2, 3, false, false, false, false)
	final := vault_advance(switched, 5, false, false, false, swept)
	stage := if final < 0 { switched } else { final }
	return vault_move(vault_role(stage, false, true), authenticated, vault_authorized(grant, current)) == 2
}

fn vault_source_cannot_cancel() bool
	ensures
		!result
{
	stage := vault_advance(2, 3, false, false, false, false)
	return vault_advance(stage, 4, false, false, false, false) == 0
}

fn vault_live_slot_safe(length int, valid_id bool) bool
	ensures
		!result
{
	return vault_reclaim(vault_parts(length), valid_id, true)
}

fn vault_refuse_old_settings(stage int, start bool, resume bool, cancel bool) bool
	ensures
		!result
{
	return vault_settings_action(stage, false, start, resume, cancel) >= 0
}

fn vault_cancel_only_prepared(stage int, same bool) bool
	ensures
		result == (same && (stage == 1 || stage == 2))
{
	action := vault_settings_action(stage, same, false, false, true)
	return action == 0 && vault_advance(stage, 4, false, false, false, false) == 0
}

fn vault_recovery_after_lost_commit(known bool, exact bool, committed bool) bool
	ensures
		result == (known && exact && !committed)
{
	return vault_binding_recovery(known, committed, exact) == 1
}

fn vault_revoked_maker_cannot_reserve(attempt int, first i64, next i64) bool
	ensures
		result == (attempt >= 0 && attempt < 4 && first > 0 && first == next)
{
	return vault_reservation(attempt, true, false, vault_authorized(first, next)) == 1
}
