module contracts

// Only a map session supplies the principal and storage root. No product,
// person, path, plugin code or schema may be chosen in the envelope.
pub fn personal_route(tool string, fields int, object bool) bool
	ensures
		result == (fields == 2 && object && (tool == 'preferences.read' || tool == 'preferences.save'))
{
	if fields != 2 || !object { return false }
	return tool == 'preferences.read' || tool == 'preferences.save'
}

pub fn personal_access(person bool, reader bool, same bool) bool
	ensures
		result == (person && reader && same)
{
	return person && same && reader
}

// Migration belongs only to declarations newer than version one.
pub fn personal_declaration(key bool, version i64, migration bool, fallback bool) bool
	ensures
		result == (key && version >= 1 && version <= 9007199254740991
			&& migration == (version > 1) && fallback)
{
	if !key || !fallback || version < 1 || version > 9007199254740991 { return false }
	return (version > 1) == migration
}

// 0 use the default, 1 validate as stored, 2 migrate then validate.
// The stored row stays intact, including on downgrade or migration failure.
pub fn personal_source(declared i64, stored i64) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (stored < 1 || stored > declared)
		(result == 1) == (stored >= 1 && stored == declared)
		(result == 2) == (stored >= 1 && stored < declared)
{
	if stored < 1 || stored > declared { return 0 }
	if stored == declared { return 1 }
	return 2
}

pub fn personal_value(declared i64, candidate i64, valid bool) bool
	ensures
		result == (declared > 0 && candidate == declared && valid)
{
	return valid && declared > 0 && declared == candidate
}

// The current row is read under the same write lock as the replacement.
// Zero means refusal. A future version cannot be overwritten by a downgrade.
pub fn personal_next(accepted bool, version i64, stored i64, revision int, expected i64) int
	ensures
		result >= 0
		(result > 0) == (accepted && version >= 1 && stored >= 0 && stored <= version
			&& revision >= 0 && revision < 2147483647 && revision == expected)
		result == 0 || result == revision + 1
{
	if !accepted || version < 1 || stored < 0 || stored > version { return 0 }
	if revision < 0 || revision >= 2147483647 || revision != expected { return 0 }
	return revision + 1
}

pub fn personal_detail(level i64, integer bool) bool
	ensures
		result == (integer && level >= 1 && level <= 4)
{
	return integer && level >= 1 && level <= 4
}
