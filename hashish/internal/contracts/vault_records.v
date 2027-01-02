module contracts

pub fn vault_authorized(admitted i64, current i64) bool
	ensures
		result == (admitted > 0 && admitted == current)
{
	return admitted > 0 && admitted == current
}

// A value is 0..64 KiB. Each native account holds at most 64 KiB
// of printable text. The nonce and tag are always present.
pub fn vault_encoding(nonce int, body int, tag int) bool
	ensures
		result == (nonce == 16 && body >= 0 && body <= 87384 && body % 4 == 0 && tag == 24)
{
	if nonce != 16 || tag != 24 || body < 0 || body > 87384 { return false }
	return body % 4 == 0
}

pub fn vault_parts(length int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (length >= 40 && length <= 65536)
		(result == 2) == (length > 65536 && length <= 87424)
{
	if length < 40 || length > 87424 { return 0 }
	return if length > 65536 { 2 } else { 1 }
}

// Only unreferenced slots may be reclaimed, including a staged write
// interrupted before publication and a replaced slot left after commit.
pub fn vault_reclaim(parts int, valid_id bool, referenced bool) bool
	ensures
		result == ((parts == 1 || parts == 2) && valid_id && !referenced)
{
	return parts >= 1 && parts <= 2 && valid_id && !referenced
}

// 0 fail, 1 already authenticated on destination, 2 move authenticated
// source. A bound destination must be opened even on a retry.
pub fn vault_move(role int, opened bool, current bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (role == 1 && opened && current)
		(result == 2) == (role == 2 && opened && current)
{
	if !opened || !current { return 0 }
	if role == 1 { return 1 }
	if role == 2 { return 2 }
	return 0
}
