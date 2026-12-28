module contracts

// Parse a prefix before the next snapshot replaces the pending suffix.
// Whether the first delta was flushed or retained, the ledger balances.
pub fn terminal_replacement_step(queued int, consumed int, due int) bool
	ensures
		result
{
	part := terminal_credit(queued, due, consumed)
	if part < 0 { return true }
	sent := terminal_flush(part, 0, true)
	if sent < 0 { return false }
	rest := queued - consumed
	if sent == 0 {
		if part >= 65536 { return false }
		return terminal_credit(rest, part, rest) == queued + due
	}
	if sent != part { return false }
	return terminal_credit(rest, 0, rest) == rest && rest + sent == queued + due
}

pub fn terminal_flush_step(due int) bool
	ensures
		result
{
	if due < 0 || due > 8454143 { return true }
	return terminal_flush(due, 50000000, true) == due
		&& terminal_flush(0, 50000000, true) == 0 && terminal_flush(due, 50000000, false) == -1
}

// Replayed or excessive acknowledgement cannot buy future credit. A
// fresh snapshot excludes all prior debt from the live output window.
pub fn terminal_snapshot_step(owed i64, ack i64, size int) bool
	ensures
		result
{
	left := terminal_remaining(owed, ack)
	if left < 0 { return true }
	total := terminal_bill(left, size)
	if total < 0 { return true }
	return terminal_lag(total, 0) == 0 && terminal_flow(false, terminal_lag(total, 0)) == 0
		&& terminal_remaining(total, left) == i64(size)
}

pub fn terminal_pause_step(owed i64, live_bytes i64, ack i64) bool
	ensures
		result
{
	if terminal_flow(false, terminal_lag(owed, live_bytes)) != 1 || ack < 0 { return true }
	left := terminal_remaining(owed, ack)
	lag := terminal_lag(left, live_bytes)
	mode := terminal_flow(true, lag)
	return lag >= 0 && (mode == 1 || mode == 2) && (mode == 2) == (left <= 65536)
}

// A command key or an input method's preliminary event never reaches
// the program, even when the original connection could type.
pub fn terminal_input_step(use bool, current bool, live bool, ready bool, command bool, ime bool) bool
	ensures
		result
{
	if !terminal_grant(true, use, current, true, ready, live) { return true }
	return use && current && ready && live && !terminal_grant(true, use, false, true, ready, live)
		&& (terminal_key_event(ime, false, false, false, true, false, command) == 2)
		== (!ime && !command)
}
