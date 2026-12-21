module contracts

// Choose the largest legal byte endpoint before backing up to a UTF-8 boundary.
pub fn context_page_end(start int, total int, limit int) int
	requires
		0 <= start && start <= total
		limit >= 0
	ensures
		start <= result
		result <= total
		result - start <= limit
		result == total || result - start == limit
{
	if limit >= total - start {
		return total
	}
	return start + limit
}

// Return the remaining bytes, or -1 when the reservation would exceed the
// budget. Charge a separator for every array item, including the first.
pub fn context_reserve(left int, encoded int, separator bool) int
	requires
		left >= 0
		encoded >= 0
	ensures
		result >= -1
		result <= left
		(result == -1) == (encoded > left || (separator && encoded == left))
		result < 0 || !separator || result == left - encoded - 1
		result < 0 || separator || result == left - encoded
{
	// Deduct the separator from the budget so a maximal length cannot wrap.
	mut available := left
	if separator {
		available--
	}
	if encoded > available {
		return -1
	}
	return available - encoded
}
