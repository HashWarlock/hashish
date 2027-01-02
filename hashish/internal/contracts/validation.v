module contracts

// At the first differing byte of two valid UTF-8 keys, UTF-16 ordering
// moves supplementary characters (F0..F4) before E000..FFFF (EE..EF).
// A continuation byte can only differ from another continuation byte.
pub fn json_key_delta(a u8, b u8) int
	ensures
		result >= -255 && result <= 255
		a > 244 || b > 244 || (result == 0) == (a == b)
		a > 244 || b > 244 || (result < 0) == ((a < b && !(a >= 238 && a < 240 && b >= 240))
			|| (a >= 240 && b >= 238 && b < 240))
{
	left := if a == 0xee || a == 0xef { int(a) + 8 } else { int(a) }
	right := if b == 0xee || b == 0xef { int(b) + 8 } else { int(b) }
	return left - right
}

// Required business information must come from the product owner.
// Generated quality fields and synchronization metadata cannot satisfy it.
pub fn schema_path_allowed(root string, path string) bool
	ensures
		!result == (root == 'quality' || path == 'meta.digest' || path == 'meta.lastGenerated'
			|| path == 'decisions.count' || path == 'decisions.examples')
{
	return root != 'quality' && path != 'meta.digest' && path != 'meta.lastGenerated'
		&& path != 'decisions.count' && path != 'decisions.examples'
}

pub const schema_non_integer = 2

// The JSON adapter supplies the decoded tag and classifies floats before
// type matching. Unsupported schema names are always refused.
pub fn schema_type_matches(wanted string, kind string, float_range int) bool
	ensures
		result == ((wanted == 'string' && kind == 'string')
			|| (wanted == 'object' && kind == 'object')
			|| (wanted == 'array' && kind == 'array')
			|| (wanted == 'null' && kind == 'null')
			|| (wanted == 'boolean' && kind == 'boolean')
			|| (wanted == 'number' && (kind == 'integer' || kind == 'float'))
			|| (wanted == 'integer' && (kind == 'integer'
				|| (kind == 'float' && -1 <= float_range && float_range <= 1))))
{
	if wanted == 'number' { return kind == 'integer' || kind == 'float' }
	if wanted == 'integer' {
		return kind == 'integer' || (kind == 'float' && float_range >= -1 && float_range <= 1)
	}
	if wanted == 'string' {
		return kind == 'string'
	}
	if wanted == 'object' {
		return kind == 'object'
	}
	if wanted == 'array' {
		return kind == 'array'
	}
	if wanted == 'null' {
		return kind == 'null'
	}
	return wanted == 'boolean' && kind == 'boolean'
}

// Only narrow unsigned values that are representable as signed integers.
pub fn schema_unsigned(value u64) (number i64, outside int)
	ensures
		(outside == 1) == (value > 9223372036854775807)
		outside == 0 || outside == 1
		outside != 0 || (number >= 0 && u64(number) == value)
{
	if value > u64(max_i64) {
		return 0, 1
	}
	return i64(value), 0
}

// The adapter supplies math.trunc(value). Only finite, integral values
// within [-2^63, 2^63) may be converted to i64. A result of 2 rejects the
// number entirely. Values beyond signed range still meet type "integer".
pub fn schema_float_range(value f64, truncated f64) int
	ensures
		result >= -1 && result <= 2
		(result == 2) == !(value == truncated && value >= -1.7976931348623157e308
			&& value <= 1.7976931348623157e308)
		result == 2 || (result == -1) == (value < -9223372036854775808.0)
		result == 2 || (result == 1) == (value >= 9223372036854775808.0)
		result != 0 || (value >= -9223372036854775808.0 && value < 9223372036854775808.0)
{
	if value != truncated || !(value >= -1.7976931348623157e308 && value <= 1.7976931348623157e308) {
		return schema_non_integer
	}
	if value < -9223372036854775808.0 {
		return -1
	}
	if value >= 9223372036854775808.0 {
		return 1
	}
	return 0
}

// Schema bounds are signed integers. An integral float or u64 outside that
// range is ordered below (-1) or above (+1) every bound without narrowing.
pub fn schema_integer_bound(actual i64, outside int, bound i64, minimum bool) bool
	ensures
		!result || (-1 <= outside && outside <= 1)
		outside != 0 || result == ((minimum && actual >= bound) || (!minimum && actual <= bound))
		outside != 1 || result == minimum
		outside != -1 || result != minimum
{
	if outside != 0 {
		return (outside == 1 && minimum) || (outside == -1 && !minimum)
	}
	if minimum {
		return actual >= bound
	}
	return actual <= bound
}

// The count of distinct items matters only for uniqueItems. Count Unicode
// code points for strings, array elements for lists and keys for objects.
pub fn schema_size(count int, minimum i64, maximum i64, unique bool, distinct int) (short bool, long bool, duplicates bool)
	requires
		count >= 0
		distinct >= 0 && distinct <= count
	ensures
		short == (count < minimum)
		long == (count > maximum)
		duplicates == (unique && distinct < count)
		(short || long || duplicates) == !(minimum <= count && count <= maximum
			&& (!unique || count == distinct))
{
	return count < minimum, count > maximum, unique && distinct != count
}

// JSON Schema required checks key presence. A catalog requirement additionally
// needs a non-null, nonblank value, or a list with at least one element.
pub fn schema_requirement(present bool, require_value bool, is_null bool, blank bool, empty_list bool) bool
	ensures
		!result || present
		require_value || result == present
		!require_value || result == (present && !is_null && !blank && !empty_list)
{
	if !present {
		return false
	}
	return !require_value || !(is_null || blank || empty_list)
}

pub const property_unrestricted = 0
pub const property_declared = 1
pub const property_additional = 2
pub const property_denied = 3

// Named properties take precedence. A closed object must never ignore an
// unknown property, even if contradictory schema facts reach this boundary.
pub fn schema_property(declared bool, extra_schema bool, forbidden bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!declared && !extra_schema && !forbidden)
		(result == 1) == declared
		(result == 2) == (!declared && extra_schema && !forbidden)
		(result == 3) == (!declared && forbidden)
{
	if declared {
		return property_declared
	}
	if forbidden {
		return property_denied
	}
	if extra_schema {
		return property_additional
	}
	return property_unrestricted
}
