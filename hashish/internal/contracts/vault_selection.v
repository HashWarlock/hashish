module contracts

// Pi Secrets selection. Stages are idle (0), reserved (1), verified (2)
// and transferring (3). Only a distinct registered source can coexist
// with the new primary. The initial reservation is never a readable key.
pub fn vault_selection_ok(stage int, primary bool, vacant bool, distinct_id bool, pending bool, distinct_key bool) bool
	ensures
		result == (primary && ((stage == 0 && vacant) || (stage == 1 && distinct_id && pending) || ((stage == 2 || stage == 3) && distinct_id && distinct_key)))
{
	if !primary { return false }
	if stage == 0 { return vacant }
	if !distinct_id { return false }
	if stage == 1 { return pending }
	return (stage == 2 || stage == 3) && distinct_key
}

// Commands 1..5 are prepare, verify, switch, cancel and complete.
// A negative answer refuses publication. Never switch an unverified
// target or roll back a switch that may already have admitted writes.
pub fn vault_advance(stage int, command int, different bool, matches bool, fresh bool, swept bool) int
	ensures
		result >= -1 && result <= 3
		(result == 1) == (stage == 0 && command == 1 && different)
		(result == 2) == (stage == 1 && command == 2 && matches && fresh)
		(result == 3) == (stage == 2 && command == 3)
		(result == 0) == ((command == 4 && stage >= 0 && stage <= 2) || (command == 5 && stage == 3 && swept))
		stage != 3 || result == -1 || result == 0
{
	if command == 1 && stage == 0 && different { return 1 }
	if command == 2 && stage == 1 && matches && fresh { return 2 }
	if command == 3 && stage == 2 { return 3 }
	if command == 4 && stage >= 0 && stage <= 2 { return 0 }
	if command == 5 && stage == 3 && swept { return 0 }
	return -1
}

// 0 unknown, 1 selected for writing, 2 readable source, 3 reserved
// or verified target. A target counts as in use but cannot open a row.
pub fn vault_role(stage int, primary bool, other bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (stage >= 0 && stage <= 3 && primary)
		(result == 2) == (!primary && stage == 3 && other)
		(result == 3) == (!primary && (stage == 1 || stage == 2) && other)
{
	if stage < 0 || stage > 3 { return 0 }
	if primary { return 1 }
	if !other || stage == 0 { return 0 }
	return if stage == 3 { 2 } else { 3 }
}

// Owner action on an exact settings snapshot. -2 requires a reload,
// -1 declines an inapplicable command, 0 cancels, 1 preflights and
// prepares, 2 continues an already committed transfer.
pub fn vault_settings_action(stage int, same bool, start bool, resume bool, cancel bool) int
	ensures
		result >= -2 && result <= 2
		(result == -2) == !same
		(result == 0) == (same && cancel && !start && !resume && (stage == 1 || stage == 2))
		(result == 1) == (same && !cancel && ((stage == 0 && start && !resume) || ((stage == 1 || stage == 2) && !start && resume)))
		(result == 2) == (same && stage == 3 && resume && !start && !cancel)
{
	if !same { return -2 }
	if start && !resume && !cancel && stage == 0 { return 1 }
	if stage == 1 || stage == 2 {
		if cancel && !start && !resume { return 0 }
		if resume && !start && !cancel { return 1 }
	}
	if stage == 3 && !start && resume && !cancel { return 2 }
	return -1
}
