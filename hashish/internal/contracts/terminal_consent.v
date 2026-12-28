module contracts

// The sandbox allocates increasing, JSON-safe request IDs. Rejected IDs
// are consumed too. A new client starts a separate sequence.
pub fn consent_next(last i64, id i64) bool
	ensures
		result == (last >= 0 && id > last && id <= 9007199254740991)
{
	if last < 0 || id > 9007199254740991 { return false }
	return id > last
}

// Times are Unix milliseconds. A renewal cannot extend this prompt past
// the earliest deadline that it has observed. Revocation is final.
pub fn consent_deadline(previous i64, now i64, original i64, fresh i64) i64
	ensures
		(result > 0) == (previous > 0 && now >= previous && original > now && fresh > now)
		result == 0 || (now < result && result <= original && result <= fresh)
		result == 0 || result == original || result == fresh
{
	if previous <= 0 || now < previous || original <= now || fresh <= now { return 0 }
	if original < fresh { return original }
	return fresh
}

// Measure from the completion of a successful draw. Ignore early keys.
// -1 is invalid, 0 waits, 1 declines and 2 accepts the exact yes key.
pub fn consent_key(asking bool, same bool, painted i64, now i64, yes bool) int
	ensures
		(result == -1) == (!asking || !same || painted < 0 || now < painted)
		result >= -1 && result <= 2
		result < 0 || (result == 0) == (now - painted < 300)
		result < 0 || (result == 2) == (now - painted >= 300 && yes)
		result < 0 || (result == 1) == (now - painted >= 300 && !yes)
{
	if !asking || !same || painted < 0 || now < painted { return -1 }
	if now - painted < 300 { return 0 }
	if yes { return 2 }
	return 1
}

// Phase 0 is idle, 1 is asking, 2 is accepted and 3 is consumed.
// Only an accepted ticket may enter a host callback. Consume it first.
pub fn consent_dispatch(phase int, same bool, live bool, grant i64, now i64) int
	ensures
		result == -1 || result == 3
		(result == 3) == (phase == 2 && same && live && now > 0 && grant > now)
{
	if phase != 2 || !same || !live { return -1 }
	if now <= 0 || now >= grant { return -1 }
	return 3
}

// Both snapshots refer to an approved regular file. The byte count of
// the transfer must equal the one selected, including for empty files.
pub fn consent_file(regular bool, identity bool, content bool, selected i64, actual i64, read int) bool
	ensures
		result == (regular && identity && content && selected >= 0 && selected <= 16777216 &&
			actual == selected && read == selected)
{
	if !regular || !identity || !content { return false }
	if selected < 0 || selected > 16777216 { return false }
	return actual == selected && read == selected
}

// A successful operation is not permission to send its receipt or bytes
// to a closed or revoked client.
pub fn consent_publish(phase int, succeeded bool, live bool, grant i64, now i64) bool
	ensures
		result == (phase == 3 && succeeded && live && now > 0 && now < grant)
{
	if phase != 3 || !succeeded || !live { return false }
	return now > 0 && now < grant
}
