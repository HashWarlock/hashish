module contracts

// No agent, MCP operation, delegated workflow or non-owner can copy a
// workspace. A restore also needs direct write access at the destination.
pub fn backup_access(action string, owner bool, direct bool, view bool, read bool, write bool) bool
	ensures
		result == (owner && direct && view && read
			&& (action == 'vroom.backup' || (action == 'vroom.restore' && write)))
		!result || (owner && direct && view && read)
		!result || action != 'vroom.restore' || write
{
	if !owner || !direct || !view || !read { return false }
	return action == 'vroom.backup' || (action == 'vroom.restore' && write)
}

// Return 1 for an available folder, 0 for an unavailable machine or
// directory, and -1 for settings which must change before another attempt.
pub fn backup_folder(full bool, reachable bool, present bool, directory bool, outside bool, safe bool) int
	ensures
		result >= -1 && result <= 1
		(result == 1) == (full && reachable && present && directory && outside && safe)
		(result == 0) == (full && (!reachable || !present))
{
	if !full { return -1 }
	if !reachable || !present { return 0 }
	if !directory || !outside || !safe { return -1 }
	return 1
}

pub fn backup_key(length int, lower_hex bool) bool
	ensures
		result == (length == 64 && lower_hex)
{
	return length == 64 && lower_hex
}

// An encrypted archive consists of a versioned eight-byte marker,
// a 12-byte nonce, the JSON payload and a 16-byte authentication tag.
pub fn backup_envelope(size int, marker bool) bool
	ensures
		result == (marker && size > 36 && size <= 16777252)
		!result || (size - 36 > 0 && size - 36 <= 16777216)
{
	return marker && size > 36 && size <= 16777252
}

pub fn backup_count(rooms int, revisions int) bool
	ensures
		result == (rooms >= 1 && rooms <= 256 && revisions >= rooms && revisions <= 4096)
{
	return rooms >= 1 && rooms <= 256 && revisions >= rooms && revisions <= 4096
}

pub fn backup_budget(used int, added int) bool
	ensures
		result == (used >= 0 && used <= 16777216 && added > 0 && added <= 16777216 - used)
		!result || (used + added > used && used + added <= 16777216)
{
	if used < 0 || used > 16777216 || added < 1 { return false }
	return added <= 16777216 - used
}

pub fn backup_revision(prior int, revision int, summary int, entry int, receipt bool) bool
	ensures
		result == (prior >= 0 && prior < 4096 && revision == prior + 1
			&& revision == summary && revision == entry && receipt)
		!result || (revision > 0 && revision <= 4096)
{
	if prior < 0 || prior >= 4096 { return false }
	return revision == prior + 1 && revision == summary && revision == entry && receipt
}

// Check the final state, including any frozen parent needed for a fork.
// Historical busy states may be stored but never restarted by recovery.
pub fn backup_ready(active int, pending_reset bool, parent_required bool, parent int, head int) bool
	ensures
		result == (active == 0 && !pending_reset && (!parent_required
			|| (parent >= 1 && head >= parent && head <= 4096)))
		!result || !parent_required || (head >= parent && parent > 0)
{
	return active == 0 && !pending_reset && (!parent_required
		|| (parent > 0 && parent <= head && head <= 4096))
}

pub fn backup_publish(complete bool, empty bool, approved bool, identity bool, key_current bool) bool
	ensures
		result == (complete && empty && approved && identity && key_current)
		!result || (complete && empty)
		!result || (identity && approved && key_current)
{
	return complete && empty && approved && identity && key_current
}

// Remote writes create only the first slot. A 409 can be a lost success
// response, a different writer, or a divergent head. Never treat it as a
// successful upload or silently replace the remote data.
pub fn backup_status(upload bool, code int, transferred bool, bytes int) int
	ensures
		result >= -1 && result <= 1
		(result == 1) == (transferred && bytes >= 0 && bytes <= 25165824
			&& ((upload && code == 201) || (!upload && code == 200 && bytes > 0)))
		(result == -1) == (transferred && upload && code == 409 && bytes >= 0 && bytes <= 25165824)
{
	if !transferred || bytes < 0 || bytes > 25165824 { return 0 }
	if upload && code == 409 { return -1 }
	if upload && code == 201 { return 1 }
	if !upload && code == 200 && bytes > 0 { return 1 }
	return 0
}

pub fn backup_gateway(tls bool, origin_only bool, host bool, server bool, token bool) bool
	ensures
		result == (tls && origin_only && host && server && token)
		!result || (tls && host && token)
{
	return tls && origin_only && host && server && token
}

pub fn backup_chunk(used int, chunk int) bool
	ensures
		result == (used >= 0 && used <= 25165824 && chunk > 0 && chunk <= 25165824 - used)
		!result || (used + chunk <= 25165824 && used + chunk > used)
{
	if used < 0 || used > 25165824 || chunk <= 0 { return false }
	return chunk <= 25165824 - used
}
