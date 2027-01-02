module roomfiles

import crypto.rand
import hashish.internal.contracts
import hashish.internal.nativefs

pub struct FileUpload {
pub:
	path string
	url  string
}

// Bound the complete component in bytes without splitting a code point.
// Validate the original before truncating, including its omitted suffix.
fn attached_name(name string, prefix string) !string {
	if !portable_name(name, 4096) || !clean(name) || prefix.len !in 1 .. 65 {
		return error(unavailable)
	}
	base := prefix + '-'
	if base.len + name.len <= 255 { return base + name }
	dot := name.last_index('.') or { -1 }
	extension := if dot > 0 && name.len - dot <= 127 { name[dot..] } else { '' }
	mut end := 255 - base.len - extension.len
	for end > 0 && name[end] & 0xc0 == 0x80 { end-- }
	return base + name[..end] + extension
}

// The host chooses the attachment directory. A participant can choose
// only a display name. One slot creates one new file.
pub fn (s FileServer) attach(sign_in string, machine string, name string) !FileUpload {
	hold := s.hold(sign_in, machine)!
	parent_dir := hold.grant.attachments
	if parent_dir == '' || parent_dir == '/' { return error(unavailable) }
	parts(parent_dir)!
	path := parent_dir + '/' + attached_name(name, rand.bytes(16)!.hex())!
	access := s.access(sign_in, machine, path, 'attach')!
	if access.lease.grant.attachments != parent_dir { return error(unavailable) }
	url := s.issue(access, 'upload', 'once')!
	return FileUpload{path, url}
}

// A replacement requires an explicit host grant and a ticket for a
// specific existing file. Neither direct PUT nor attachment can replace.
pub fn (s FileServer) upload(sign_in string, machine string, path string) !string {
	return s.prepare_upload(sign_in, machine, path, true, false)!
}

fn (s FileServer) prepare_upload(sign_in string, machine string, path string, replace bool, exact bool) !string {
	initial := s.access(sign_in, machine, path, 'upload')!
	if !initial.lease.grant.use_machine { return error(unavailable) }
	selected := s.locate(initial)!
	access := selected.access
	if exact && access.lease.request.path != path { return error_with_code(unavailable, 409) }
	grant := access.lease.grant
	if !grant.use_machine || selected.at.kind !in ['missing', 'file'] { return error(unavailable) }
	if selected.at.kind == 'file' {
		if !replace { return error_with_code(unavailable, 409) }
		if !grant.replace_files || !initial.lease.grant.replace_files { return error(unavailable) }
		snap := s.workspace.prefix(access.lease.request, 0)!
		return s.issue(Access{ ...access, replacement: snap.file }, 'upload', 'once')!
	}
	return s.issue(access, 'upload', 'once')!
}

fn (s FileServer) may_write(access Access, signed bool, size i64) bool {
	req := access.lease.request
	initial := access.lease.grant
	now := s.workspace.authorize(req)
	s.workspace.validate_grant(access.lease, now) or { return false }
	replacing := access.replacement != none
	if source := access.source {
		fresh := s.workspace.authorize(source.request)
		s.workspace.validate_grant(source, fresh) or { return false }
		if replacing && (!source.grant.replace_files || !fresh.replace_files) { return false }
	}
	parent_dir := req.path.all_before_last('/')
	destination := parent_dir != '' && initial.attachments == parent_dir && now.attachments == parent_dir
	return contracts.file_write(s.current(access.reader), signed, destination, req.action == 'attach',
		initial.use_machine, now.use_machine, size)
		&& contracts.upload_replace(replacing, req.action == 'attach', signed, now.use_machine,
			initial.replace_files && now.replace_files)
}

pub struct UploadOutcome {
pub:
	status    int
	size      i64
	committed bool
	warning   string
}

@[params]
pub struct UploadOptions {
pub:
	cancelled fn () bool = not_cancelled
	progress  fn (i64)   = ignore_upload_progress
}

fn ignore_upload_progress(_ i64) {}

fn upload_error(status int) UploadOutcome {
	return UploadOutcome{ status: status }
}

fn landing_result(status int, bytes i64, result nativefs.Landing) UploadOutcome {
	final := contracts.upload_outcome(status, result.renamed)
	warning := match contracts.upload_warning(result.renamed, result.finished) {
		0 { '' }
		1 { 'directorySync' }
		else { 'cleanup' }
	}
	return UploadOutcome{final, if result.renamed { bytes } else { i64(0) }, result.renamed, warning}
}

struct UploadCursor {
mut:
	status int = 500
	offset i64
}

fn (mut cursor UploadCursor) consume(sink nativefs.UploadSink, declared i64, receive fn (int) ![]u8,
	guard fn (i64) bool, options UploadOptions) int {
	for {
		if options.cancelled() { return 400 }
		if !guard(cursor.offset) { return 403 }
		chunk := receive(262144) or { return 400 }
		code := contracts.upload_part(declared, cursor.offset, chunk.len)
		if code != 200 || chunk.len == 0 {
			mut synced := false
			if code == 200 {
				sink.flush() or { return 500 }
				synced = true
			}
			stopped := options.cancelled()
			return contracts.upload_ready(code, synced, guard(cursor.offset), stopped)
		}
		if options.cancelled() { return 400 }
		if !guard(cursor.offset + chunk.len) { return 403 }
		sink.append(chunk) or { return 500 }
		cursor.offset += chunk.len
		options.progress(cursor.offset)
	}
	return 500
}

fn (s FileServer) begin_upload() bool {
	mut tickets := s.tickets
	tickets.gate.lock()
	defer { tickets.gate.unlock() }
	if tickets.uploads >= 8 { return false }
	tickets.uploads++
	return true
}

fn (s FileServer) end_upload() {
	mut tickets := s.tickets
	tickets.gate.lock()
	tickets.uploads--
	tickets.gate.unlock()
}

// One server can issue multiple valid tickets before a replacement.
// Serialize publication for a given logical name across panels.
fn (s FileServer) start_writer(key string) bool {
	mut tickets := s.tickets
	tickets.gate.lock()
	defer { tickets.gate.unlock() }
	if key in tickets.writers { return false }
	tickets.writers[key] = true
	return true
}

fn (s FileServer) stop_writer(key string) {
	mut tickets := s.tickets
	tickets.gate.lock()
	tickets.writers.delete(key)
	tickets.gate.unlock()
}

// The adapter supplies at most the requested bytes per call. Empty means
// EOF. A declared size of -1 accepts a chunked body up to and including
// 2 GiB. A cut, cancelled or revoked body never reaches the final name.
pub fn (s FileServer) put_stream(target string, sign_in string, declared i64,
	receive fn (int) ![]u8, options UploadOptions) UploadOutcome {
	if target.len > 12800 { return upload_error(400) }
	length := contracts.upload_length(declared)
	if length != 200 { return upload_error(length) }
	if !s.begin_upload() { return upload_error(429) }
	defer { s.end_upload() }
	mut access := Access{}
	signed := target.contains('?')
	if signed {
		pair := target.split(token_param)
		if pair.len != 2 || sign_in != '' { return upload_error(401) }
		access = s.claim(pair[0], pair[1], true) or { return upload_error(401) }
	} else {
		reader := s.reader(sign_in) or { return upload_error(401) }
		at := s.parse(target) or { return upload_error(400) }
		if at.route != 'upload' { return upload_error(405) }
		if at.machine !in s.workspace.scope.mounts { return upload_error(404) }
		lease := s.workspace.acquire(at.machine, at.path, at.route) or { return upload_error(403) }
		access = Access{ reader: reader, lease: lease }
	}
	req := access.lease.request
	if req.action !in ['attach', 'upload'] { return upload_error(403) }
	guard := fn [s, access, signed] (size i64) bool {
		return s.may_write(access, signed, size)
	}
	if !guard(0) { return upload_error(403) }
	if options.cancelled() { return upload_error(400) }
	root := s.workspace.scope.mounts[req.machine] or { return upload_error(403) }
	names := parts(req.path) or { return upload_error(400) }
	if names.len == 0 { return upload_error(400) }
	key := req.machine + req.path
	if !s.start_writer(key) { return upload_error(409) }
	defer { s.stop_writer(key) }
	if req.action == 'attach' {
		nativefs.create_folders_under(root, names[..names.len - 1], fn [guard] () bool {
			return guard(0)
		}) or { return upload_error(if guard(0) { 409 } else { 403 }) }
	}
	at := nativefs.locate_under(root, names) or { return upload_error(409) }
	placement := contracts.upload_target(access.replacement != none, at.kind == 'missing',
		at.kind == 'file', at.count >= names.len - 1)
	if placement != 200 { return upload_error(placement) }
	stage := '.vroom-upload-' + (rand.bytes(16) or { return upload_error(500) }).hex()
	mut cursor := &UploadCursor{}
	if !guard(0) { return upload_error(403) }
	result := nativefs.land_under(root, names, stage, access.replacement,
		fn [mut cursor, declared, receive, guard, options] (sink nativefs.UploadSink) i64 {
			cursor.status = cursor.consume(sink, declared, receive, guard, options)
			return if cursor.status == 200 { cursor.offset } else { i64(-1) }
		}) or { return upload_error(500) }
	outcome := landing_result(cursor.status, cursor.offset, result)
	if outcome.committed { s.tell(req) }
	return outcome
}

struct BufferedUpload {
mut:
	offset int
}

// Compatibility adapter for a host that already owns the whole body.
pub fn (s FileServer) put(target string, sign_in string, data []u8) int {
	mut body := &BufferedUpload{}
	result := s.put_stream(target, sign_in, i64(data.len), fn [mut body, data] (limit int) ![]u8 {
		start := body.offset
		body.offset += if data.len - start > limit { limit } else { data.len - start }
		return data[start..body.offset]
	})
	return result.status
}
