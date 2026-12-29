module roomssh

import json2

struct Pin {
	key         string
	fingerprint string
}

struct Fixture {
	revision string
	rows     []Pin
}

fn pins() ![]Pin {
	text := $embed_file('@VMODROOT/hashish/internal/roomssh/testdata/pi-ssh-hosts.json').to_string()
	ref := json2.decode[Fixture](text, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.rows.len == 9
	return ref.rows
}

fn endpoint() !Target {
	rows := pins()!
	return Target{'sha256:' + 'a'.repeat(64), 'billing', '00000000-0000-0000-0000-000000000001', 'build', 'build.test', 2222, 'developer', rows[0].key, rows[1].key}
}

fn test_pinned_public_keys_and_invalid_inputs() ! {
	for p in pins()! {
		assert fingerprint(p.key)! == p.fingerprint
	}
	t := endpoint()!
	for key in ['', 'ssh-ed25519 YQ==', t.host_public_key + '\nother host',
		t.host_public_key.replace('ssh-ed25519', 'ssh-rsa'), '-----BEGIN PRIVATE KEY-----',
		t.host_public_key + ' client@host'] {
		if _ := fingerprint(key) {
			assert false
		}
	}
	for host in ['', '-option', 'profile@build', 'build.test.', 'build.test:2022', 'a..b', 'node\ndetail',
		'a/b'] {
		if _ := request(Target{ ...t, host: host }) {
			assert false
		}
	}
	if _ := request(Target{ ...t, user: '-unsafe' }) {
		assert false
	}
	if _ := request(Target{ ...t, port: 0 }) {
		assert false
	}
}

fn allowed(q Request) Grant {
	return Grant{true, true, true, 1, max_i64, q.host_fingerprint, q.client_fingerprint}
}

fn test_deny_before_transport() ! {
	t := endpoint()!
	g := allowed(request(t)!)
	for a in [Grant{ ...g, member: false }, Grant{ ...g, active: false }, Grant{ ...g, work: false },
		Grant{ ...g, generation: 0 }, Grant{ ...g, expires_ms: 1 },
		Grant{ ...g, host_fingerprint: 'different' }, Grant{ ...g, client_fingerprint: 'different' }] {
		if _ := check_connection(t, fn [a] (_ Request) Grant { return a }, fn (_ Target) !(int, string) {
			panic('denied grant reached transport')
		}) {
			assert false
		}
	}
}

struct Access {
mut:
	calls int
}

fn test_withdrawn_grant_and_transport_refusal() ! {
	t := endpoint()!
	for mode in ['changed', 'revoked', 'wrong host', 'wrong client', 'expired', 'rejected', 'output',
		'private', 'ok'] {
		mut state := &Access{}
		receipt := check_connection(t, fn [mut state, mode] (q Request) Grant {
			state.calls++
			g := allowed(q)
			if state.calls == 1 { return g }
			return match mode {
				'changed' { Grant{ ...g, generation: 2 } }
				'revoked' { Grant{ ...g, work: false } }
				'wrong host' { Grant{ ...g, host_fingerprint: 'withdrawn' } }
				'wrong client' { Grant{ ...g, client_fingerprint: 'withdrawn' } }
				'expired' { Grant{ ...g, expires_ms: 1 } }
				else { g }
			}
		}, fn [mode] (_ Target) !(int, string) {
			if mode == 'private' { return error('private peer details') }
			if mode == 'rejected' { return 255, 'vroom-ready\n' }
			if mode == 'output' { return 0, 'private peer details' }
			return 0, 'vroom-ready\n'
		}) or {
			assert err.msg() == refused && mode != 'ok'
			continue
		}
		assert mode == 'ok' && receipt == request(t)!.host_fingerprint
		assert state.calls == 2
	}
}
