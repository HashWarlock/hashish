module roomfiles

import crypto.rand
import hashish.internal.contracts
import hashish.internal.nativefs

pub struct FileUpload {
pub:
	path string
	url  string
}

// The host explicitly places one upload directory on the machine grant.
// A participant chooses a display name only. A new random component and
// the exclusive file open keep repeated names distinct and immutable.
pub fn (s FileServer) attach(sign_in string, machine string, name string) !FileUpload {
	if !component(name) || name.len > 222 || !clean(name) { return error(unavailable) }
	hold := s.hold(sign_in, machine)!
	parent_dir := hold.grant.attachments
	if parent_dir == '' || parent_dir == '/' { return error(unavailable) }
	parts(parent_dir)!
	path := parent_dir + '/' + rand.bytes(16)!.hex() + '-' + name
	access := s.access(sign_in, machine, path, 'attach')!
	if access.lease.grant.attachments != parent_dir { return error(unavailable) }
	url := s.issue(access, 'upload', 'once')!
	return FileUpload{path, url}
}

pub fn (s FileServer) upload(sign_in string, machine string, path string) !string {
	access := s.access(sign_in, machine, path, 'upload')!
	if !access.lease.grant.use_machine { return error(unavailable) }
	return s.issue(access, 'upload', 'once')!
}

fn (s FileServer) may_write(access Access, slot bool, size i64) bool {
	req := access.lease.request
	initial := access.lease.grant
	now := s.workspace.authorize(req)
	parent_dir := req.path.all_before_last('/')
	destination := parent_dir != '' && initial.attachments == parent_dir && now.attachments == parent_dir
	return contracts.file_write(s.allowed(access) && admitted(req, now) && now.generation == initial.generation,
		slot, destination, req.action == 'attach', initial.use_machine, now.use_machine, size)
}

// Accept an already bounded request body from the host's PUT handler.
// This entry point never accepts a reader's direct bearer for an upload.
pub fn (s FileServer) put(target string, sign_in string, data []u8) int {
	if target.len > 12800 { return 400 }
	if i64(data.len) > (i64(2147483647) + 1) { return 413 }
	mut access := Access{}
	signed := target.contains('?')
	if signed {
		pair := target.split(token_param)
		if pair.len != 2 || sign_in != '' { return 401 }
		access = s.claim(pair[0], pair[1], true) or { return 401 }
	} else {
		reader := s.reader(sign_in) or { return 401 }
		at := s.parse(target) or { return 400 }
		if at.route != 'upload' { return 405 }
		lease := s.workspace.acquire(at.machine, at.path, at.route) or { return 403 }
		access = Access{ reader: reader, lease: lease }
	}
	req := access.lease.request
	if req.action !in ['attach', 'upload'] { return 403 }
	size := i64(data.len)
	guard := fn [s, access, signed, size] () bool {
		return s.may_write(access, signed, size)
	}
	if !guard() { return 403 }
	root := s.workspace.scope.mounts[req.machine] or { return 403 }
	names := parts(req.path) or { return 400 }
	nativefs.create_file_under(root, names, data, req.action == 'attach', guard) or {
		return if guard() { 409 } else { 403 }
	}
	return 200
}
