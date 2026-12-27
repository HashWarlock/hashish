module contracts

// A previously valid setting cannot survive revocation as an active
// policy. Reopening a different provider cannot pick up this override.
pub fn reopen_budget_step(saved bool, same_provider bool, offered bool, approved bool,
	revision int, selected_at int, enabled bool) int
	ensures
		(result == -1) == (!approved || revision <= 0 || (saved && (selected_at <= 0
			|| selected_at > revision || (same_provider && !offered))))
		(result == 1) == (approved && saved && same_provider && offered && selected_at > 0
			&& selected_at <= revision && enabled)
		result >= -1 && result <= 1
{
	if !approved || revision <= 0 || (saved && (selected_at <= 0 || selected_at > revision)) { return -1 }
	selection := budget_selection(saved, same_provider, offered)
	if selection < 0 { return -1 }
	if !enabled { return 0 }
	return selection
}

// For equal numeric values a disabled room can suppress even a blocking
// threshold. A missing warning override preserves explicit zero.
pub fn pressure_budget_step(tokens i64, window i64, reserve i64, margin i64, advances bool,
	enabled bool, room int, worker_model int, room_model int) int
	ensures
		result >= 0 && result <= 2
		!advances || room != 0 || room_model == 1 || result == 0
		result != 2 || (advances && window > reserve && tokens > window - reserve)
		result != 1 || (margin > 0 && tokens <= window - reserve)
{
	if !summary_budget(window, reserve, 1, margin) { return 0 }
	if !budget_enabled(enabled, room, worker_model, room_model) { return 0 }
	return summary_pressure(tokens, window - reserve, window - reserve - margin, advances)
}
