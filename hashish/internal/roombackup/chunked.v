module roombackup

// V port of Pi backup/chunked-remote.ts, MIT. See docs/vroom/PI-LICENSE.
import hashish.internal.contracts

// An empty piece is allowed. Only end signals EOF, after this piece.
pub struct BodyPiece {
pub:
	bytes []u8
	end   bool
}

pub type BatchSource = fn () !BodyPiece

// No credential, target or device identifier is supplied by the producer.
pub struct BatchRemote {
pub:
	session string
	begin   fn (BatchSlot) !BatchStart @[required]
	append  fn (string, []u8) !        @[required]
	finish  fn (string) !BatchResult   @[required]
	abort   fn (string) !              @[required]
}

pub fn (r BatchRemote) put(name string, after i64, to i64, archive bool, read BatchSource) !BatchResult {
	named := name.starts_with(r.session + '.')
	copy_id := if named { name[r.session.len + 1..] } else { '' }
	scope := contracts.backup_scope(valid_session(r.session), name == r.session, named, valid_copy(copy_id))
	if scope == 0 || !contracts.backup_range(after, to, scope == 1 || valid_copy(copy_id)) {
		return error(upload_invalid)
	}
	start := r.begin(BatchSlot{after, to, archive, copy_id})!
	if result := start.result {
		if start.upload != '' || !result.valid() { return error(upload_invalid) }
		return result
	}
	if start.upload == '' { return error(upload_invalid) }
	mut sent := false
	defer {
		if !sent { r.abort(start.upload) or {} }
	}
	mut pending := []u8{cap: chunk_bytes}
	for {
		part := read()!
		mut pos := 0
		for pos < part.bytes.len {
			count := contracts.upload_take(pending.len, part.bytes.len - pos)
			if count <= 0 { return error(upload_invalid) }
			pending << part.bytes[pos..pos + count]
			pos += count
			if pending.len == chunk_bytes {
				r.append(start.upload, pending)!
				pending.clear()
			}
		}
		if part.end { break }
	}
	if pending.len > 0 { r.append(start.upload, pending)! }
	sent = true
	answer := r.finish(start.upload)!
	if !answer.valid() { return error(upload_invalid) }
	return answer
}

pub fn (all Uploads) remote(session string) BatchRemote {
	return BatchRemote{
		session: session
		begin:   fn [all, session] (slot BatchSlot) !BatchStart { return all.begin(session, slot)! }
		append:  fn [all, session] (id string, data []u8) ! { all.append(session, id, data)! }
		finish:  fn [all, session] (id string) !BatchResult { return all.finish(session, id)! }
		abort:   fn [all, session] (id string) ! { all.abort(session, id)! }
	}
}
