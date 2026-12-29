module roomssh

import crypto.rand
import crypto.sha256
import encoding.base64
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import os
import time

const refused = 'Vroom SSH connection unavailable'

pub struct Target {
pub:
	principal         string
	product           string
	room              string
	machine           string
	host              string
	port              int
	user              string
	host_public_key   string
	client_public_key string
}

pub struct Request {
pub:
	principal          string
	product            string
	room               string
	machine            string
	host               string
	port               int
	user               string
	host_fingerprint   string
	client_fingerprint string
}

pub struct Grant {
pub:
	member             bool
	active             bool
	work               bool
	generation         i64
	expires_ms         i64
	host_fingerprint   string
	client_fingerprint string
}

pub struct Tools {
pub:
	ssh          string
	agent_socket string
}

// Only public keys with a canonical base64-encoded SSH wire blob are valid.
// OpenSSH performs algorithm and signature verification during connection.
pub fn fingerprint(key string) !string {
	if key.len !in 16 .. 8193 { return error(refused) }
	fields := key.split(' ')
	if fields.len != 2 || fields[0] !in ['ssh-ed25519', 'ssh-rsa', 'ecdsa-sha2-nistp256',
		'ecdsa-sha2-nistp384', 'ecdsa-sha2-nistp521'] {
		return error(refused)
	}
	blob := base64.decode_strict(fields[1]) or { return error(refused) }
	size := fields[0].len
	if blob.len <= 4 + size || blob[..4] != [u8(0), 0, 0, u8(size)]
		|| blob[4..4 + size].bytestr() != fields[0] || base64.encode(blob) != fields[1] {
		return error(refused)
	}
	return 'SHA256:' + base64.encode(sha256.sum(blob)).trim_right('=')
}

fn valid_host(host string) bool {
	if host.len !in 1 .. 254 { return false }
	for label in host.split('.') {
		if label.len !in 1 .. 64 || label.starts_with('-') || label.ends_with('-')
			|| !label.bytes().all(it.is_alnum() || it == `-`) {
			return false
		}
	}
	return true
}

fn request(t Target) !Request {
	if !model.valid_principal(t.principal) || !roomfs.valid_product(t.product) || !roomfs.valid_room(t.room)
		|| !roomfs.valid_product(t.machine) || !valid_host(t.host) || t.user.len !in 1 .. 65
		|| t.user.starts_with('-') || !t.user.bytes().all(it.is_alnum() || it in [`-`, `_`, `.`])
		|| t.port !in 1 .. 65536 {
		return error(refused)
	}
	return Request{t.principal, t.product, t.room, t.machine, t.host, t.port, t.user, fingerprint(t.host_public_key)!, fingerprint(t.client_public_key)!}
}

fn (g Grant) live(first Grant, started i64) bool {
	return contracts.facet_grant(g.member, g.active, g.work, started, time.now().unix_milli(),
		first.generation, g.generation, first.expires_ms, g.expires_ms)
}

// Every reconnect repeats admission, key verification and the final grant
// check. Never cache an approval, run a caller-provided command or return
// any peer output. A successful receipt identifies only the public host key.
pub fn connect(target Target, authorize fn (Request) Grant, tools Tools) !string {
	return check_connection(target, authorize, fn [tools] (t Target) !(int, string) {
		return probe(t, tools)!
	})!
}

fn check_connection(t Target, authorize fn (Request) Grant, dial fn (Target) !(int, string)) !string {
	q := request(t)!
	start := time.now().unix_milli()
	first := authorize(q)
	admitted := contracts.ssh_admit(q.host != '' && q.machine != '', first.live(first, start),
		first.host_fingerprint == q.host_fingerprint, first.client_fingerprint == q.client_fingerprint, q.port)
	if !admitted { return error(refused) }
	status, reply := dial(t) or { return error(refused) }
	last := authorize(q)
	if !contracts.ssh_result(admitted, last.live(first, start), last.host_fingerprint == q.host_fingerprint,
		last.client_fingerprint == q.client_fingerprint, status, reply in [
			'vroom-ready\n',
			'vroom-ready\r\n',
		]) {
		return error(refused)
	}
	return q.host_fingerprint
}

fn probe(t Target, tools Tools) !(int, string) {
	if !os.is_abs_path(tools.ssh) || !os.is_file(tools.ssh)
		|| os.file_name(tools.ssh).to_lower_ascii() !in ['ssh', 'ssh.exe'] {
		return error(refused)
	}
	mut env := {
		'LC_ALL': 'C'
	}
	$if !windows {
		if !os.is_abs_path(tools.agent_socket) || tools.agent_socket.contains_u8(0) {
			return error(refused)
		}
		env['SSH_AUTH_SOCK'] = tools.agent_socket
	}
	dir := os.join_path(os.real_path(os.temp_dir()), 'vroom-ssh-' + rand.bytes(16)!.hex())
	os.mkdir(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	os.write_file(os.join_path(dir, 'known_hosts'), 'vroom-approved ' + t.host_public_key + '\n')!
	os.write_file(os.join_path(dir, 'identity.pub'), t.client_public_key + '\n')!
	args := ['-F', 'none', '-n', '-T', '-oBatchMode=yes', '-oStrictHostKeyChecking=yes',
		'-oHostKeyAlias=vroom-approved', '-oUserKnownHostsFile=./known_hosts',
		'-oGlobalKnownHostsFile=none', '-oUpdateHostKeys=no', '-oCheckHostIP=no',
		'-oVerifyHostKeyDNS=no', '-oControlMaster=no', '-oControlPath=none', '-oClearAllForwardings=yes',
		'-oForwardAgent=no', '-oForwardX11=no', '-oPreferredAuthentications=publickey',
		'-oIdentitiesOnly=yes', '-i', './identity.pub', '-oConnectionAttempts=1', '-oConnectTimeout=5',
		'-p', t.port.str(), '-l', t.user, '--', t.host, 'echo vroom-ready']
	mut proc := nativeprocess.launch_environment(tools.ssh, args, env, dir)!
	defer { proc.close() }
	mut response := ''
	mut diagnostics := 0
	timer := time.new_stopwatch()
	for {
		running, output, diagnostic := proc.poll()!
		diagnostics += diagnostic.len
		if !contracts.ssh_budget(timer.elapsed().milliseconds(), response.len + output.len, diagnostics) {
			return error(refused)
		}
		response += output
		if !running { return proc.finish(), response }
		if output == '' && diagnostic == '' { time.sleep(time.millisecond) }
	}
	return error(refused)
}
