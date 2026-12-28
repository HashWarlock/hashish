module contracts

pub fn personal_revocation_step(reader bool, same bool, valid bool) bool
	ensures
		result
{
	access := personal_access(true, reader, same)
	next := personal_next(access && personal_value(1, 1, valid), 1, 0, 0, 0)
	return (next == 1) == (reader && same && valid)
}

pub fn personal_downgrade_step(stored i64, declared i64, revision int) bool
	ensures
		result
{
	read := personal_source(declared, stored)
	write := personal_next(true, declared, stored, revision, revision)
	return stored <= declared || (read == 0 && write == 0)
}

pub fn personal_withdrawn_step(stored i64, valid bool) bool
	ensures
		result
{
	allowed := personal_value(0, 0, valid)
	return personal_source(0, stored) == 0 && personal_next(allowed, 0, stored, 0, 0) == 0
}

pub fn personal_upgrade_step(version i64, valid bool) bool
	ensures
		result
{
	active := personal_declaration(true, version, true, true)
	source := personal_source(version, 1)
	migrated := personal_value(version, version, valid)
	return !active || (source == 2 && migrated == valid && !personal_value(version, 1, true))
}

pub fn personal_stale_step(revision int, level i64) bool
	ensures
		result
{
	accepted := personal_value(1, 1, personal_detail(level, true))
	next := personal_next(accepted, 1, 1, revision, revision)
	return next == 0 || personal_next(true, 1, 1, next, revision) == 0
}

pub fn personal_invalid_step(requested i64, level i64, integer bool) bool
	ensures
		result
{
	value := personal_value(1, requested, personal_detail(level, integer))
	write := personal_next(value, 1, 0, 0, 0)
	return write == 0 || (requested == 1 && integer && level >= 1 && level <= 4)
}
