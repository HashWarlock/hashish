module contracts

// Durable accepts stop and length as terminal answers. A length stop
// without text is a usage receipt only. It cannot retract a saved prefix.
pub fn completion_text(reason string, size int, output int, valid bool) bool
	ensures
		result == ((reason == 'stop' || reason == 'length')
			&& output >= 0 && output <= 10000000
			&& ((size > 0 && size <= 4096 && valid) || (reason == 'length' && size == 0 && output == 0)))
{
	if reason != 'length' && reason != 'stop' { return false }
	if output < 0 || output > 10000000 { return false }
	if size == 0 { return reason == 'length' && output == 0 }
	return valid && size > 0 && size <= 4096
}

// The inclusive prompt count already contains cached reads. An absent
// window disables this advisory. No branch grants another request.
pub fn completion_overflow(reason string, input int, output int, window int) bool
	ensures
		result == (window >= 1 && window <= 10000000 && input >= 0 && input <= 10000000
			&& output >= 0 && output <= 10000000
			&& ((reason == 'stop' && input > window)
				|| (reason == 'length' && output == 0 && input * 100 >= window * 99)))
{
	if window < 1 || window > 10000000 || input < 0 || input > 10000000 || output < 0
		|| output > 10000000 { return false }
	if reason == 'stop' { return input > window }
	return reason == 'length' && output == 0 && input * 100 >= window * 99
}

// A trusted declaration describes the original generation limit, before
// provider clamping. A caller or a completion cannot opt into recovery.
pub fn completion_budget(tokens i64, reports_reason bool) bool
	ensures
		result == (reports_reason && tokens >= 1 && tokens <= 10000000)
{
	if !reports_reason { return false }
	return tokens > 0 && tokens <= 10000000
}

// The provider can underreport input. A short length stop is an independent
// observation, including when the model's context window is unknown.
pub fn completion_short(reason string, output int, original int) bool
	ensures
		result == (reason == 'length' && original > 0 && original <= 10000000
			&& output >= 0 && output < original)
		!result || (output < 10000000 && output < original)
{
	if reason != 'length' || original <= 0 || original > 10000000 { return false }
	return output >= 0 && output < original
}

// A zero-output terminal receipt contributes an empty assistant turn to
// model history. It never acquires a transcript ordinal or an unread mark.
pub fn completion_receipt(action string, role string, status string, has_body bool, reason string,
	zero_output bool, inherited bool, reset int, revision int) bool
	ensures
		result == (action == 'respond' && role == 'assistant' && status == 'completed'
			&& !has_body && reason == 'length' && zero_output && revision > 0 && reset >= 0
			&& (reset == 0 || (!inherited && revision > reset)))
{
	if revision <= 0 || reset < 0 || (reset != 0 && (inherited || revision <= reset)) { return false }
	if action != 'respond' || role != 'assistant' || status != 'completed' { return false }
	return !has_body && reason == 'length' && zero_output
}

// A previous pointer must strictly decrease within one room and reset.
// Zero ends the chain. An unindexed legacy prefix is read separately.
pub fn completion_link(previous int, current int, floor int, head int) bool
	ensures
		result == (floor >= 0 && current > floor && current <= head
			&& (previous == 0 || (previous > floor && previous < current)))
		!result || (current > 0 && previous >= 0 && previous < current)
{
	if floor < 0 || current <= floor || current > head { return false }
	return previous == 0 || (previous > floor && previous < current)
}
