module roombackup

import compress.gzip
import encoding.base64
import hashish.internal.contracts
import hashish.internal.model { sha }
import hashish.internal.nativefs
import hashish.internal.storage
import net.urllib
import os
import rand
import time

// A dedicated server credential. Never reuse a person's OAuth access
// token, take a gateway from the archive, or accept a URL on the CLI.
pub struct Radius {
pub:
	gateway string
	server  string
	token   string
}

const unavailable = 'Radius workspace backup unavailable'
const wire_limit = 25165824

// One immutable Chord v2 batch, containing an encrypted application
// document. This is a Vroom snapshot and never a native Pi server store.
const log_start = '{"v":2,"seq":1,"nextId":2,"writes":[{"kind":"document.create","record":{"id":1,"owner":"hashish","namespace":"session","kind":"vroom.backup","history":"rewindable","createdAt":1,"revision":1,"version":1,"fingerprint":""},"base":{"version":1,"fingerprint":"","value":"'
const log_end = '"}}]}\n'

fn encode_batch(data []u8) ![]u8 {
	line := log_start + base64.encode(data) + log_end
	if !contracts.backup_chunk(0, line.len) { return error(invalid) }
	return gzip.compress(line.bytes())!
}

@[heap]
struct BatchBuffer {
mut:
	data []u8
	full bool
}

fn decode_batch(data []u8) ![]u8 {
	if !contracts.backup_chunk(0, data.len) { return error(invalid) }
	mut buffer := &BatchBuffer{}
	n := gzip.decompress_with_callback(data, fn [mut buffer] (chunk []u8, _ voidptr) int {
		if !contracts.backup_chunk(buffer.data.len, chunk.len) {
			buffer.full = true
			return 0
		}
		buffer.data << chunk
		return chunk.len
	}, voidptr(0)) or { return error(invalid) }
	if buffer.full || n != buffer.data.len { return error(invalid) }
	line := buffer.data.bytestr()
	if line.len <= log_start.len + log_end.len || !line.starts_with(log_start)
		|| !line.ends_with(log_end) { return error(invalid) }
	text := line[log_start.len..line.len - log_end.len]
	raw := base64.decode(text)
	if base64.encode(raw) != text { return error(invalid) }
	return raw
}

fn (r Radius) endpoint(scope Scope, upload bool) !string {
	parsed := urllib.parse(r.gateway) or { return error(unavailable) }
	origin := 'https://' + parsed.host
	valid := contracts.backup_gateway(r.gateway.starts_with('https://'), r.gateway == origin,
		parsed.host.len in 1 .. 505 && parsed.host.bytes().all(it.is_alnum() || it in [`.`, `:`, `-`]),
		r.server.len in 1 .. 129 && r.server.bytes().all(it.is_alnum() || it in [`-`, `_`]),
		r.token.len in 1 .. 4097 && r.token.bytes().all(it > 32 && it < 127))
	if !valid { return error(unavailable) }
	// A slot name reveals neither the product nor its owner.
	id := 'vroom-' + sha(scope.associated()!.bytestr())[7..]
	suffix := if upload { '?to=1' } else { '' }
	return origin + '/v1/servers/' + r.server + '/sync/sessions/' + id + '/batches/0' + suffix
}

// System curl supplies TLS certificate validation. Bound output on disk,
// reject redirects and avoid bearer credentials in process arguments.
// The only payload files here are encrypted, never plaintext or headers.
fn (r Radius) transfer(scope Scope, upload bool, body []u8, before fn () !Authorization) ![]u8 {
	url := r.endpoint(scope, upload)!
	exe := os.find_abs_path_of_executable('curl') or { return error(unavailable) }
	temp := os.join_path(os.temp_dir(), 'vroom-transfer-' + rand.uuid_v4())
	os.mkdir(temp, mode: 0o700) or { return error(unavailable) }
	input := os.join_path(temp, 'batch')
	output := os.join_path(temp, 'reply')
	defer {
		os.rm(input) or {}
		os.rm(output) or {}
		os.rmdir(temp) or {}
	}
	mut args := ['--disable', '--silent', '--globoff', '--proto', '=https', '--max-time', '30',
		'--max-filesize', wire_limit.str(), '--output', output, '--write-out', '%{http_code}',
		'--header', 'pi-sync-protocol: 1', '--url', url]
	if upload {
		if !contracts.backup_chunk(0, body.len) { return error(invalid) }
		storage.write_new(input, body.bytestr()) or { return error(unavailable) }
		args << ['--upload-file', input, '--header', 'Content-Type: application/gzip']
	}
	mut env := {'LC_ALL': 'C'}
	for name in ['SystemRoot', 'SYSTEMROOT', 'CURL_CA_BUNDLE', 'SSL_CERT_FILE', 'SSL_CERT_DIR'] {
		if value := os.getenv_opt(name) { env[name] = value }
	}
	header := 'Authorization: Bearer ' + r.token
	$if windows {
		env['HASHISH_TRANSFER_HEADER'] = header
		args << ['--variable', '%HASHISH_TRANSFER_HEADER', '--expand-header', '{{HASHISH_TRANSFER_HEADER}}']
	} $else {
		args << ['--header', '@-']
	}
	mut p := os.new_process(exe)
	p.set_args(args)
	p.set_environment(env)
	p.set_redirect_stdio()
	// The server arbitrates slot creation atomically via HTTP 201/409.
	// A GET is only a read. Its payload still has to pass local publication.
	auth := before()!
	if !auth.approved || !auth.identity || !auth.key_current { return error(unavailable) }
	p.run()
	defer { p.close() }
	if p.pid <= 0 { return error(unavailable) }
	$if !windows {
		p.stdin_write(header)
		os.fd_close(p.stdio_fd[0])
		p.stdio_fd[0] = -1
	}
	timer := time.new_stopwatch()
	for p.is_alive() {
		if timer.elapsed() > 35 * time.second || os.file_size(output) > wire_limit {
			p.signal_kill()
			p.wait()
			return error(unavailable)
		}
		time.sleep(10 * time.millisecond)
	}
	p.wait()
	status := contracts.http_status(p.stdout_slurp())
	size := os.file_size(output)
	if size > wire_limit { return error(unavailable) }
	match contracts.backup_status(upload, status, p.code == 0, int(size)) {
		1 {}
		-1 { return error('Radius backup name already used or remote history changed') }
		else { return error(unavailable) }
	}
	if upload { return []u8{} }
	result := nativefs.snapshot_under(temp, ['reply'], wire_limit, none) or { return error(unavailable) }
	return result.data
}
