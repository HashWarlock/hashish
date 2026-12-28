module contracts

// Reserve a pair of JSON-safe revisions, one for each edge of apply.
// A failed reload also retires references held across that attempt.
pub fn surface_reload(revision i64, applying bool, closed bool) i64
	ensures
		(result >= 0) == (!closed && !applying && revision >= 0 && revision <= 9007199254740989)
		result == -1 || (result == revision + 2 && result > revision && result <= 9007199254740991)
{
	if applying || closed || revision < 0 || revision > 9007199254740989 { return -1 }
	return revision + 2
}

// Registered contributions and the viewer must both be current. The
// trusted host supplies the authorization facts, never the message.
pub fn surface_access(viewer bool, packs bool, closed bool, applying bool) bool
	ensures
		result == (viewer && packs && !closed && !applying)
{
	return !closed && !applying && viewer && packs
}

// Client and snapshot tickets are scoped to one host by their handles.
pub fn surface_read(mounted bool, allowed bool, revision i64, held i64) bool
	ensures
		result == (mounted && allowed && held >= 0 && held == revision)
{
	if !mounted || !allowed { return false }
	return held >= 0 && held == revision
}

// Recheck access and attachment after a callback, before delivery.
pub fn surface_delivery(before bool, after bool, attached bool, initial bool, changed bool) bool
	ensures
		result == (before && after && attached && (initial || changed))
		after || !result
		attached || !result
{
	if !before || !after || !attached { return false }
	return initial || changed
}

pub fn surface_message(declared bool, same bool, plain bool, count int) bool
	ensures
		result == (declared && same && plain && count >= 0 && count <= 32)
{
	return declared && same && plain && count >= 0 && count <= 32
}

// Try an original catalog after an absent or failed override. Never
// retry a failed contribution as its own same-locale fallback.
pub fn surface_original(own bool, same bool, failed bool, missing bool) bool
	ensures
		result == (own && !same && (missing || failed))
{
	return own && !same && (missing || failed)
}

pub fn surface_hour(hour int) int
	ensures
		(result == 0) == (hour < 0 || hour > 23)
		hour < 0 || hour > 23 || (result >= 1 && result <= 12)
		hour != 0 || result == 12
		hour < 1 || hour > 12 || result == hour
		hour < 13 || hour > 23 || result == hour - 12
{
	if hour < 0 || hour > 23 { return 0 }
	if hour == 0 { return 12 }
	if hour > 12 { return hour - 12 }
	return hour
}

// UTC, Gregorian years 1000 through 9999. Reject values before conversion.
pub fn surface_timestamp(millis i64) bool
	ensures
		result == (millis >= -30610224000000 && millis < 253402300800000)
{
	return millis >= -30610224000000 && millis < 253402300800000
}

// Append one digit while constructing a four-place decimal fraction.
pub fn surface_digit(prefix int, digit int) int
	ensures
		(result == -1) == (prefix < 0 || prefix > 999 || digit < 0 || digit > 9)
		result == -1 || (result >= 0 && result <= 9999 && result == prefix * 10 + digit)
{
	if prefix < 0 || prefix > 999 || digit < 0 || digit > 9 { return -1 }
	return prefix * 10 + digit
}

// The magnitude rounds half up. Exactly 1000 passes one unit to the
// integral part. Keeping sign handling separate also preserves minus zero.
pub fn surface_thousandths(digits int) int
	ensures
		(result == -1) == (digits < 0 || digits > 9999)
		result == -1 || (result >= 0 && result <= 1000)
		result == -1 || (result * 10 - 5 <= digits && digits < result * 10 + 5)
		(result == 1000) == (digits >= 9995 && digits <= 9999)
{
	if digits < 0 || digits > 9999 { return -1 }
	return (digits + 5) / 10
}

pub fn surface_carry(integral i64, rounded int) i64
	ensures
		(result == -1) == (integral < 0 || integral > 9007199254740991 || rounded < 0 || rounded > 1000 || (integral == 9007199254740991 && rounded == 1000))
		result == -1 || (result >= 0 && result <= 9007199254740991)
		result == -1 || rounded != 1000 || result == integral + 1
		result == -1 || rounded == 1000 || result == integral
{
	if integral < 0 || integral > 9007199254740991 || rounded < 0 || rounded > 1000 { return -1 }
	if rounded != 1000 { return integral }
	if integral == 9007199254740991 { return -1 }
	return integral + 1
}
