module hashish

// The broker still checks skill registration and tool denials after this grant.
fn agent_has_grant(registered bool, master bool, granted bool) bool
	ensures
		!result || registered
		!result || master || granted
		!registered || !master || result
		!registered || !granted || result
{
	return registered && (master || granted)
}

// Choose the largest legal byte endpoint before backing up to a UTF-8 boundary.
fn context_page_end(start int, total int, limit int) int
	requires
		0 <= start && start <= total
		limit >= 0
	ensures
		start <= result && result <= total
		result - start <= limit
		result == total || result - start == limit
{
	if limit >= total - start {
		return total
	}
	return start + limit
}
