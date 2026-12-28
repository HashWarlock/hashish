module contracts

pub fn migration_interrupted_step(verified bool, backup bool) bool
	ensures
		result == (verified && backup)
{
	recovery := migration_step(false, true, true, false, true)
	return recovery == 2 && migration_resume(true, verified, true, backup)
}

pub fn migration_collision_step(apply bool, complete bool) bool
	ensures
		result
{
	return migration_step(true, true, complete, false, apply) == 0
		&& !migration_resume(complete, true, false, true)
}

pub fn migration_preview_step(stores int, checked int) bool
	ensures
		result
{
	return !migration_publish(false, stores, checked, true, true)
		&& migration_step(false, true, true, false, false) == 0
		&& migration_step(true, false, false, true, false) == 0
}

pub fn migration_worker_refusal_step(current bool, stopped bool) bool
	ensures
		result == (current && stopped)
{
	source := migration_source(true, !stopped, false, true)
	task := migration_task(false, if current { 3 } else { 2 }, 3)
	checked := if task { 2 } else { 1 }
	return source && migration_publish(true, 2, checked, true, true)
}

pub fn migration_reopen_step(version int) bool
	ensures
		result
{
	return !(migration_schema(version, true, true) && migration_schema(version, false, true))
		&& migration_step(true, false, false, true, true) == 3
}

pub fn migration_history_step(version int, expected int, reader bool) bool
	ensures
		result
{
	return migration_document(version, expected, true, reader, true, true) != 2
		&& !migration_cell(version, expected, reader) == (version <= 0 || version > expected || (version < expected && !reader))
}
