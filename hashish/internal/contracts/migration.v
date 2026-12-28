module contracts

// Pi reset migration, performed only on a stopped installation's copy.
// 0 refuse, 1 build a new copy, 2 finish an interrupted swap,
// 3 finish housekeeping after the new directory became visible.
pub fn migration_step(data bool, stage bool, complete bool, published bool, apply bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (data && !stage && !complete && !published)
		(result == 2) == (!data && stage && complete && !published && apply)
		(result == 3) == (data && !stage && !complete && published && apply)
		(!data || !stage) || result == 0
{
	if data && !stage && !complete {
		if !published { return 1 }
		if apply { return 3 }
	}
	if !data && stage && complete && !published && apply { return 2 }
	return 0
}

pub fn migration_source(store bool, running bool, restore bool, private_dir bool) bool
	ensures
		result == (store && !running && !restore && private_dir)
{
	if !store || !private_dir { return false }
	return !running && !restore
}

// A preview can never authorize the first rename. All stores, including
// the server, must have passed their checks before writing a marker.
pub fn migration_publish(apply bool, stores int, checked int, unchanged bool, free bool) bool
	ensures
		result == (apply && stores >= 1 && stores <= 1024 && checked == stores && unchanged && free)
{
	if !apply || !unchanged || !free { return false }
	return stores > 0 && stores <= 1024 && stores == checked
}

pub fn migration_resume(marked bool, verified bool, source_absent bool, backup_safe bool) bool
	ensures
		result == (marked && verified && source_absent && backup_safe)
{
	if !marked || !verified { return false }
	return source_absent && backup_safe
}

// The reset adds only Chord's schema marker 4. Neither unknown versions
// nor an already converted database may enter the rewriting path.
pub fn migration_schema(version int, converting bool, intact bool) bool
	ensures
		result == (intact && ((converting && version == 3) || (!converting && version == 4)))
{
	if !intact { return false }
	if converting { return version == 3 }
	return version == 4
}

// 0 incompatible, 1 keep, 2 drop, 3 reset. Classify unknown Pi tables
// separately from unrelated plugins and Chord and Durable definitions.
pub fn migration_table(known bool, owned bool, managed bool, exact bool, removed bool, supported bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == ((!known && !owned) || (known && !managed))
		(result == 2) == ((!known && owned) || (known && managed && exact && removed))
		(result == 3) == (known && managed && exact && !removed && supported)
		(result == 0) == (known && managed && (!exact || (!removed && !supported)))
{
	if !known {
		if owned { return 2 }
		return 1
	}
	if !managed { return 1 }
	if !exact { return 0 }
	if removed { return 2 }
	if !supported { return 0 }
	return 3
}

// 0 refuse, 1 restamp the existing history, 2 reconstruct the latest
// value and write a new base. Never discard rewindable Durable history.
pub fn migration_document(version int, expected int, fingerprint bool, reader bool,
	protected_history bool, target bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (target && version > 0 && version == expected && fingerprint)
		(result == 2) == (target && version > 0 && version < expected && reader && !protected_history)
		(version > 0 && version <= expected) || result == 0
{
	if !target || version <= 0 || version > expected { return 0 }
	if version == expected {
		if fingerprint { return 1 }
		return 0
	}
	if reader && !protected_history { return 2 }
	return 0
}

// Job records are external to the ordinary document schema.
// 1 leave alone, 2 remove an obsolete run, 3 rewrite bases.
pub fn migration_job(known bool, target bool, matches bool, reshaped bool, current bool) int
	ensures
		(result == 1) == (!known || (target && matches && current))
		(result == 2) == (known && (!target || (!matches && !reshaped)))
		(result == 3) == (known && target && (matches || reshaped) && (!matches || !current))
{
	if !known { return 1 }
	if !target || (!matches && !reshaped) { return 2 }
	if matches && current { return 1 }
	return 3
}

pub fn migration_task(terminal bool, version int, expected int) bool
	ensures
		result == (terminal || (version == expected && expected > 0))
{
	if terminal { return true }
	return expected > 0 && version == expected
}

// Never stamp an unreadable or newer cell as a fresh reset value.
pub fn migration_cell(version int, expected int, reader bool) bool
	ensures
		result == (version > 0 && version <= expected && (version == expected || reader))
{
	if version < 1 || version > expected { return false }
	return version == expected || reader
}

// SQLite sidecars are folded in by backup. Leave cache and stale upload
// heads out of the copy, retaining backup control files.
pub fn migration_copy(cache bool, sidecar bool, head bool, control bool) bool
	ensures
		result == (!cache && !sidecar && (!head || control))
{
	if cache || sidecar { return false }
	return !head || control
}
