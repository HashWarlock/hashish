module contracts

// Only a marked payload gives $bytes special meaning. An object with
// that key must be exactly one in-range integer reference.
pub fn payload_leaf(marked bool, marker bool, keys int, integer bool, index i64, count int) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!marked || !marker)
		(result == 1) == (marked && marker && keys == 1 && integer && index >= 0
			&& count >= 1 && count <= 65536 && index < count)
		result != 1 || (index >= 0 && index < count)
{
	if !marked || !marker { return 0 }
	if keys == 1 && integer && count >= 1 && count <= 65536 && index >= 0 && index < count { return 1 }
	return 2
}

pub fn payload_origin(marked bool, marker bool, binary bool) bool
	ensures
		result == ((!marked || !marker) && (!binary || marked))
		!result || !binary || marked
		!result || !marked || !marker
{
	return (!marked || !marker) && (!binary || marked)
}

pub fn payload_fits(used int, size int, limit int) bool
	ensures
		result == (limit >= 0 && limit <= 4194304 && used >= 0 && used <= limit && size >= 0
			&& size <= limit - used)
		!result || (used + size >= 0 && used + size <= limit)
{
	return limit >= 0 && limit <= 4194304 && used >= 0 && used <= limit && size >= 0
		&& size <= limit - used
}

// The byte table's presence is distinct from a nonempty table. Only a
// reviewed entry in the live binding may opt into the extended transport.
pub fn fixture_payload_mode(granted bool, selected bool, marked bool, args bool, result_bytes bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (granted && !selected && !marked)
		(result == 2) == (granted && selected && (args || result_bytes) && marked == args)
		result == 0 || granted
		result != 1 || !marked
{
	if !granted { return 0 }
	if !selected { return if marked { 0 } else { 1 } }
	if (!args && !result_bytes) || marked != args { return 0 }
	return 2
}

pub fn fixture_payload_fits(extended bool, marked bool, wire int, raw int) bool
	ensures
		result == (wire >= 1 && wire <= 1064960 && raw >= 0 && raw <= 1048576 && raw < wire
			&& wire - raw <= 16384 && (raw == 0 || marked) && (wire <= 16384 || (extended && marked)))
		!result || (wire >= 1 && wire <= 1064960 && raw >= 0 && raw <= 1048576)
		!result || extended || wire <= 16384
		!result || marked || raw == 0
{
	if wire < 1 || wire > 1064960 || raw < 0 || raw > 1048576 || raw >= wire { return false }
	return wire - raw <= 16384 && (raw == 0 || marked) && (wire <= 16384 || (extended && marked))
}

pub fn fixture_payload_release(open bool, admitted bool, identity bool, extended bool, wire int) bool
	ensures
		result == (open && admitted && identity && wire >= 1 && (wire <= 16384
			|| (extended && wire <= 1064960)))
		!result || (open && admitted && identity)
		!result || extended || wire <= 16384
{
	return open && admitted && identity && wire >= 1
		&& (wire <= 16384 || (extended && wire <= 1064960))
}

// RFC 6455 uses a 7, 16 or 64 bit length. Control frames cannot opt in.
pub fn fixture_header(binary bool, length int) int
	ensures
		result == 0 || result == 2 || result == 4 || result == 10
		(result == 2) == (length >= 0 && length <= 125)
		(result == 4) == (binary && length >= 126 && length <= 65535)
		(result == 10) == (binary && length >= 65536 && length <= 1064960)
{
	if length < 0 || length > 1064960 { return 0 }
	if length <= 125 { return 2 }
	if !binary { return 0 }
	return if length <= 65535 { 4 } else { 10 }
}
