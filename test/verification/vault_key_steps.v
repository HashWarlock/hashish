module contracts

fn vault_read_never_creates(locked bool, readable bool, size int, valid bool) bool
	ensures
		!result
{
	return vault_record(locked, readable, size, valid, false) == 2
}

fn vault_repeat_does_not_replace(locked bool, readable bool, size int, valid bool) bool
	ensures
		result == (locked && readable && size == 0)
{
	return vault_record(locked, readable, size, valid, true) == 2
}

fn vault_reread_after_insert(locked bool, readable bool, size int, valid bool) bool
	ensures
		result == (locked && readable && size == 64 && valid)
{
	attempt := vault_record(true, true, 0, false, true)
	actual := vault_record(locked, readable, size, valid, false)
	return attempt == 2 && actual == 3
}

fn vault_other_key(locked bool, readable bool, size int, valid bool, length int, fp bool,
	retire bool) bool
	ensures
		!result
{
	record := vault_record(locked, readable, size, valid, false)
	return vault_use(record, length, fp, false, retire) >= 2
}

fn vault_retirement(locked bool, readable bool, size int, valid bool, length int, fp bool,
	matches bool) bool
	ensures
		result == (locked && readable && size == 64 && valid && length == 32 && fp && matches)
{
	record := vault_record(locked, readable, size, valid, false)
	return vault_use(record, length, fp, matches, true) == 3
}
