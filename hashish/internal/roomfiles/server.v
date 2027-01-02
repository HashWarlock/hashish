module roomfiles

// Transport-neutral Files routes for a host that has already authenticated
// the caller. A sign-in is a host-side lookup key, never a request parameter.
// Anonymous requests may only present an exact, short-lived URL capability.
import crypto.rand
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import net.urllib
import sync
import time

pub struct FileSession {
pub:
	person     bool
	member     bool
	principal  string
	generation i64
	expires_ms i64
}

struct Reader {
	sign_in string
	session FileSession
}

struct Access {
	reader      Reader
	lease       Lease
	source      ?Lease
	replacement ?nativefs.LocalIdentity
}

struct Ticket {
	address string
	access  Access
	issued  i64
	expires i64
	once    bool
	slot    string
}

struct Tickets {
mut:
	gate    &sync.Mutex = sync.new_mutex()
	rows    map[string]Ticket
	uploads int
	writers map[string]bool
	watches map[string]WatchEntry
	changes map[string]u64
	clock   u64
	floor   u64
}

@[noinit]
pub struct FileServer {
	workspace Workspace
	session   fn (string) FileSession @[required]
	relay     string
	tickets   &Tickets
}

pub fn file_server(workspace Workspace, session fn (string) FileSession, relay string) !FileServer {
	if !valid_relay(relay) { return error(unavailable) }
	return FileServer{workspace, session, relay, &Tickets{}}
}

fn (s FileServer) valid(session FileSession, generation i64) bool {
	return contracts.file_session(session.person, session.principal == s.workspace.scope.principal,
		session.member, generation, session.generation, session.expires_ms, time.now().unix_milli())
}

fn (s FileServer) reader(id string) !Reader {
	if !model.valid_digest(id) { return error(unavailable) }
	session := s.session(id)
	if !s.valid(session, session.generation) { return error(unavailable) }
	return Reader{id, session}
}

fn (s FileServer) current(reader Reader) bool {
	return s.valid(reader.session, reader.session.generation)
		&& s.valid(s.session(reader.sign_in), reader.session.generation)
}

fn (s FileServer) allowed(access Access) bool {
	if source := access.source { s.workspace.recheck(source) or { return false } }
	s.workspace.recheck(access.lease) or { return false }
	return s.current(access.reader)
}

fn (s FileServer) access(id string, machine string, path string, action string) !Access {
	return Access{ reader: s.reader(id)!, lease: s.workspace.acquire(machine, path, action)! }
}

const token_param = '?pi-roam-token='

fn (s FileServer) address(route string, machine string, path string) !string {
	names := parts(path)!
	if names.len == 0 || !model.plan_id(machine) { return error(unavailable) }
	return s.transfer_address(route, machine, path)!
}

fn (s FileServer) issue(access Access, route string, lasts string) !string {
	duration := match lasts {
		'', 'once' { 60000 }
		'hour' { 3600000 }
		'day' { 86400000 }
		else { return error(unavailable) }
	}
	req := access.lease.request
	address := s.address(route, req.machine, req.path)!
	token := rand.bytes(32)!.hex()
	key := model.sha(token)
	slot := if req.action == 'attach' { rand.bytes(32)!.hex() } else { '' }
	if !s.allowed(access) { return error(unavailable) }
	mut tickets := s.tickets
	tickets.gate.lock()
	defer { tickets.gate.unlock() }
	now := time.now().unix_milli()
	for k, row in tickets.rows {
		if now >= row.expires { tickets.rows.delete(k) }
	}
	if tickets.rows.len >= 1024 || key in tickets.rows { return error(unavailable) }
	tickets.rows[key] = Ticket{address, access, now, now + duration, duration == 60000, model.sha(slot)}
	return address + token_param + token + if slot == '' { '' } else { '&slot=' + slot }
}

// The first exact match atomically claims a one-shot ticket. Check all
// host callbacks outside the lock. Never fall back to direct access when
// an address carries an invalid token.
fn (s FileServer) claim(address string, query string, writing bool) !Access {
	fields := query.split('&slot=')
	if fields.len > 2 || (fields.len == 2 && (fields[1].len != 64 || !fields[1].bytes().all(it.is_hex_digit()))) {
		return error(unavailable)
	}
	token := fields[0]
	slot := if fields.len == 2 { fields[1] } else { '' }
	if token.len != 64 || !token.bytes().all(it.is_hex_digit()) { return error(unavailable) }
	key := model.sha(token)
	mut tickets := s.tickets
	tickets.gate.lock()
	row := tickets.rows[key] or {
		tickets.gate.unlock()
		return error(unavailable)
	}
	writable := row.access.lease.request.action in ['upload', 'attach']
	exact := row.address == address && writable == writing && row.slot == model.sha(slot)
	if exact && row.once { tickets.rows.delete(key) }
	tickets.gate.unlock()
	if !exact { return error(unavailable) }
	// Credential failure is 401. A valid writer who lost the machine
	// grant must reach may_write, which returns 403 without opening a file.
	active := if writing { s.current(row.access.reader) } else { s.allowed(row.access) }
	if !contracts.file_ticket(exact, active, true, row.issued, row.expires,
		time.now().unix_milli()) {
		return error(unavailable)
	}
	return row.access
}

pub fn (s FileServer) download(sign_in string, machine string, path string, lasts string) !string {
	selected := s.locate(s.access(sign_in, machine, path, 'download')!)!
	if selected.at.kind != 'file' { return error(unavailable) }
	return s.issue(selected.access, 'download', lasts)!
}

pub fn (s FileServer) page(sign_in string, machine string, path string) !string {
	selected := s.locate(s.access(sign_in, machine, path, 'page')!)!
	name := selected.access.lease.request.path.all_after_last('/')
	if selected.at.kind != 'file' || file_view(name, [], 'text')!.kind != 'page' {
		return error(unavailable)
	}
	return s.issue(selected.access, 'page', 'hour')!
}

struct Target {
	route   string
	machine string
	path    string
}

fn (s FileServer) parse(address string) !Target {
	fields := address.split('/')
	if fields.len !in 7 .. 71 || fields[0] != '' || fields[1] != 'x' || fields[2] != 'pi.files'
		|| fields[3] !in ['download', 'page', 'upload'] || fields[4] != s.workspace.scope.room
		|| !model.plan_id(fields[5]) {
		return error(unavailable)
	}
	mut segments := []string{}
	for raw in fields[6..] { segments << urllib.path_unescape(raw)! }
	path := segments_path(segments)!
	if s.address(fields[3], fields[5], path)! != address { return error(unavailable) }
	return Target{fields[3], fields[5], path}
}

struct BodyStream {
	server FileServer
	access Access
	file   nativefs.LocalIdentity
mut:
	gate      &sync.Mutex = sync.new_mutex()
	offset    i64
	remaining i64
	busy      bool
	closed    bool
}

@[noinit]
pub struct FileResponse {
	stream ?&BodyStream
pub:
	status  int
	headers map[string]string
}

fn refused(status int) FileResponse {
	return FileResponse{
		status:  status
		headers: {
			'Cache-Control': 'private, no-store'
		}
	}
}

// Pass the original, unnormalized request target and the host's verified
// sign-in digest (empty for a URL capability). Only GET and HEAD are reads.
pub fn (s FileServer) serve(method string, target string, sign_in string, byte_range string) FileResponse {
	if method !in ['GET', 'HEAD'] { return refused(405) }
	if target.len > 12800 || byte_range.len > 8192 { return refused(400) }
	mut access := Access{}
	if target.contains('?') {
		pair := target.split(token_param)
		if pair.len != 2 || sign_in != '' || method != 'GET' { return refused(401) }
		access = s.claim(pair[0], pair[1], false) or { return refused(401) }
	} else {
		reader := s.reader(sign_in) or { return refused(401) }
		at := s.parse(target) or { return refused(400) }
		if at.route == 'upload' { return refused(405) }
		if at.machine !in s.workspace.scope.mounts { return refused(404) }
		lease := s.workspace.acquire(at.machine, at.path, at.route) or { return refused(403) }
		access = Access{ reader: reader, lease: lease }
	}
	selected := s.locate(access) or { return refused(403) }
	// A signed address names the canonical file. A subsequent symlink
	// at that address must never redirect its authority to another file.
	if target.contains('?') && selected.access.lease.request.path != access.lease.request.path {
		return refused(403)
	}
	access = selected.access
	req := access.lease.request
	snapshot := s.workspace.prefix(req, 0) or { return refused(404) }
	size := snapshot.file.size
	if size > max_byte_position || snapshot.file.inode == 0 { return refused(404) }
	span := interval(byte_range, size)
	headers := response_headers(req.path.all_after_last('/'), req.action == 'page', s.relay,
		size, span) or { return refused(404) }
	if !s.allowed(access) { return refused(403) }
	if method == 'HEAD' || span.length == 0 {
		return FileResponse{ status: span.status, headers: headers }
	}
	return FileResponse{
		status:  span.status
		headers: headers
		stream:  &BodyStream{
			server:    s
			access:    access
			file:      snapshot.file
			offset:    span.offset
			remaining: span.length
		}
	}
}

// Copies share a single cursor. Cancelling drops even a read in flight.
pub fn (response FileResponse) close() {
	mut stream := response.stream or { return }
	stream.gate.lock()
	stream.closed = true
	stream.gate.unlock()
}

pub fn (response FileResponse) pull() ![]u8 {
	mut stream := response.stream or { return []u8{} }
	stream.gate.lock()
	if stream.closed || stream.busy {
		stream.gate.unlock()
		return error(unavailable)
	}
	want := contracts.file_chunk(stream.remaining)
	if want == 0 {
		stream.gate.unlock()
		return []u8{}
	}
	stream.busy = true
	offset := stream.offset
	stream.gate.unlock()
	server := stream.server
	req := stream.access.lease.request
	before_read := server.allowed(stream.access)
	mut bytes := []u8{}
	if before_read {
		names := parts(req.path) or {
			response.close()
			return error(unavailable)
		}
		root := server.workspace.scope.mounts[req.machine] or {
			response.close()
			return error(unavailable)
		}
		bytes = nativefs.range_under(root, names, stream.file, offset, want) or {
			response.close()
			return error(unavailable)
		}
	}
	after_read := before_read && server.allowed(stream.access)
	stream.gate.lock()
	defer { stream.gate.unlock() }
	stream.busy = false
	if !contracts.file_send(!stream.closed, before_read, after_read, stream.offset == offset,
		want, bytes.len) {
		stream.closed = true
		return error(unavailable)
	}
	stream.offset += bytes.len
	stream.remaining -= bytes.len
	return bytes
}
