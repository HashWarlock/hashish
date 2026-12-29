module contracts

// An internal host supplies the private directory and the product and
// principal scope. The vault ID never doubles as an OS account name.
pub fn vault_identity(canonical bool, scope_valid bool, size int, alphabet bool) bool
	ensures
		result == (canonical && scope_valid && size >= 1 && size <= 128 && alphabet)
{
	if !canonical || !scope_valid || !alphabet { return false }
	return size >= 1 && size <= 128
}

// 0 refuses an unavailable or malformed record, 1 means absent,
// 2 allows one provisioning attempt, 3 reads the existing key.
pub fn vault_record(locked bool, readable bool, size int, lower_hex bool, provision bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (locked && readable && size == 0 && !provision)
		(result == 2) == (locked && readable && size == 0 && provision)
		(result == 3) == (locked && readable && size == 64 && lower_hex)
		!readable || size == 0 || result != 2
		locked || result == 0
{
	if !locked || !readable { return 0 }
	if size == 0 { return if provision { 2 } else { 1 } }
	if size != 64 || !lower_hex { return 0 }
	return 3
}

// Both load and retirement require the actual registered key.
// A malformed record is a backend failure, distinct from missing.
pub fn vault_use(record int, length int, fingerprint bool, matches bool, retire bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (record == 1 || (record == 3 && length == 32 && (!fingerprint || !matches)))
		(result == 2) == (record == 3 && length == 32 && fingerprint && matches && !retire)
		(result == 3) == (record == 3 && length == 32 && fingerprint && matches && retire)
		!retire || result != 2
		!matches || fingerprint || result < 2
{
	if record == 1 { return 1 }
	if record != 3 || length != 32 { return 0 }
	if !fingerprint || !matches { return 1 }
	return if retire { 3 } else { 2 }
}
