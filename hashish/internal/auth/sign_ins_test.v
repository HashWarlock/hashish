module auth

import hashish.internal.model
import os
import rand

@[heap]
struct SignInProbe {
mut:
	now    i64 = 1
	epoch  i64 = 1
	block  string
	fail   bool
	change string
	writes int
	items  map[string][]u8
}

fn (probe &SignInProbe) grant(op string) i64 {
	if probe.block == op { return 0 }
	return probe.epoch
}

fn (mut probe SignInProbe) put(scope string, value []u8) !string {
	if probe.fail { return error('private native error') }
	probe.writes++
	key := probe.writes.str()
	probe.items[scope + key] = value.clone()
	if probe.change == 'write' { probe.epoch++ }
	return key
}

fn (mut probe SignInProbe) read(scope string, token string) ![]u8 {
	if probe.change == 'read' { probe.epoch++ }
	value := probe.items[scope + token] or { return error('missing') }
	return value.clone()
}

fn (mut probe SignInProbe) erase(scope string, token string) ! {
	probe.items.delete(scope + token)
}

fn (mut p SignInProbe) host() !SignIns {
	return new_sign_ins('checkout', model.sha('ann'), fn [p] (op string, _ string, _ string, _ string, _ string) i64 {
		return p.grant(op)
	}, fn [p] () i64 { return p.now },
		SignInVault{
			put:   fn [mut p] (s string, data []u8) !string { return p.put(s, data)! }
			read:  fn [mut p] (s string, k string) ![]u8 {
				return p.read(s, k)!
			}
			erase: fn [mut p] (s string, k string) ! { p.erase(s, k)! }
		})!
}

fn destination(id string) SignInDestination {
	return SignInDestination{model.sha('ann'), id, 'provider', 'board', 'primary', 'thing'}
}

fn keep_synthetic(raw []u8) !PreparedCredential {
	return PreparedCredential{ value: raw.clone(), metadata: '{"account":"Synthetic"}' }
}

fn unexpected_prepare(_ []u8) !PreparedCredential {
	assert false
	return error('unexpected')
}

fn unexpected_use(_ []u8) ! {
	assert false
}

fn must_refuse(host SignIns, item SignInDestination) {
	if _ := host.save(item, unexpected_prepare) {
		assert false
	} else {
		assert err.msg() == no_attempt
	}
}

fn test_grant_survives_mismatch_but_is_consumed_before_prepare() ! {
	mut p := &SignInProbe{}
	host := p.host()!
	defer { host.close() }
	p.block = 'start'
	if _ := host.start('provider', 'web', 'board', 'primary') {
		assert false
	}
	p.block = ''
	id := host.start('provider', 'web', 'board', 'primary')!
	d := destination(id)
	must_refuse(host, d)
	mut raw := '{"key":"demo"}'.bytes()
	host.finish(id, raw)!
	raw[0] = 1
	if _ := host.finish(id, '{}'.bytes()) {
		assert false
	}
	for bad in [SignInDestination{ ...d, person: model.sha('leo') },
		SignInDestination{ ...d, flow: 'other' }, SignInDestination{ ...d, attempt: 'other' },
		SignInDestination{ ...d, thing: 'another' }, SignInDestination{ ...d, target: '' },
		SignInDestination{ ...d, binding: 'unbound' }, SignInDestination{ ...d, binding: 'bad' }] {
		must_refuse(host, bad)
	}
	p.block = 'save'
	must_refuse(host, d)
	p.block = ''
	saved := host.save(d, fn [host, d] (bytes []u8) !PreparedCredential {
		must_refuse(host, d)
		assert bytes == '{"key":"demo"}'.bytes()
		return keep_synthetic(bytes)!
	})!
	assert saved.metadata == '{"account":"Synthetic"}'
	assert !saved.str().contains(saved.token)
	must_refuse(host, d)
	assert p.writes == 1
	p.block = 'read'
	if _ := host.with_credential(d.flow, d.thing, d.target, saved.token, unexpected_use) {
		assert false
	}
	p.block = ''
	if _ := host.with_credential(d.flow, d.thing, 'wrong', saved.token, unexpected_use) {
		assert false
	}
	host.with_credential(d.flow, d.thing, d.target, saved.token, fn (bytes []u8) ! {
		assert bytes == '{"key":"demo"}'.bytes()
	})!
	p.change = 'read'
	if _ := host.with_credential(d.flow, d.thing, d.target, saved.token, unexpected_use) {
		assert false
	}
	p.block = 'erase'
	if _ := host.forget(d.flow, d.thing, d.target, saved.token) {
		assert false
	}
	assert p.items.len == 1
	p.block = ''
	host.forget(d.flow, d.thing, d.target, saved.token)!
	assert p.items.len == 0
}

fn held_destination(host SignIns) !SignInDestination {
	id := host.hold('provider', '{"grant":1}'.bytes())!
	return SignInDestination{ ...destination(id), binding: 'unbound', target: '' }
}

fn test_consumed_attempt_is_not_restored_after_failure_or_revocation() ! {
	mut p := &SignInProbe{}
	host := p.host()!
	defer { host.close() }
	for bad in ['', '{"dup":1,"dup":2}', 'x', '\x00', '"\xff"', '"' + 'é'.repeat(32768) + '"'] {
		if _ := host.hold('provider', bad.bytes()) {
			assert false
		}
	}
	for reason in ['provider', 'encoding', 'oversize', 'metadata', 'native', 'revoke', 'cancel',
		'rollback'] {
		d := held_destination(host)!
		must_refuse(host, SignInDestination{ ...d, binding: 'thing' })
		p.fail = reason == 'native'
		p.change = if reason == 'rollback' { 'write' } else { '' }
		if _ := host.save(d, fn [mut p, host, d, reason] (bytes []u8) !PreparedCredential {
			match reason {
				'provider' { return error('private provider message') }
				'encoding' { return PreparedCredential{ value: '{'.bytes() } }
				'oversize' {
					return PreparedCredential{ value: ('"' + 'é'.repeat(32768) + '"').bytes() }
				}
				'metadata' { return PreparedCredential{ value: bytes.clone(), metadata: 'bad' } }
				'revoke' { p.epoch++ }
				'cancel' { host.cancel(d.attempt) }
				else {}
			}
			return keep_synthetic(bytes)!
		}) {
			assert false
		} else {
			assert err.msg() == if reason == 'oversize' {
				credential_too_large
			} else {
				credential_failed
			}
		}
		must_refuse(host, d)
		assert p.items.len == 0
	}
	assert p.writes == 1
}

fn test_replacement_revocation_deadlines_and_shutdown() ! {
	mut p := &SignInProbe{}
	host := p.host()!
	held := held_destination(host)!
	first := host.start('provider', 'web', 'board', 'primary')!
	second := host.start('provider', 'web', 'board', 'primary')!
	if _ := host.finish(first, '{}'.bytes()) {
		assert false
	}
	p.now += 599999
	host.finish(second, '{}'.bytes())!
	p.now++
	host.sweep()
	assert second in host.state.entries
	p.now += 300000
	must_refuse(host, held)
	assert second in host.state.entries
	p.now += 599999
	must_refuse(host, destination(second))
	assert host.state.entries.len == 0
	third := host.start('provider', 'web', 'board', 'primary')!
	p.now += 600000
	if _ := host.finish(third, '{}'.bytes()) {
		assert false
	}
	d := held_destination(host)!
	p.epoch++
	must_refuse(host, d)
	for _ in 0 .. 32 { held_destination(host)! }
	if _ := held_destination(host) {
		assert false
	}
	host.close()
	assert host.state.entries.len == 0
	if _ := host.start('provider', 'web', 'board', 'primary') {
		assert false
	}
}

fn test_private_keyring_reopen_and_erase() ! {
	if os.getenv('HASHISH_TEST_KEYSTORE') != '1' { return }
	scope := rand.uuid_v4()
	person := model.sha('ann')
	grant := fn (_ string, _ string, _ string, _ string, _ string) i64 { return 1 }
	host := sign_ins(scope, person, grant)!
	payload := ('{"synthetic":"' + 'é'.repeat(4096) + '"}').bytes()
	attempt := host.hold('provider', payload)!
	d := SignInDestination{ ...destination(attempt), binding: 'unbound', target: '' }
	saved := host.save(d, keep_synthetic)!
	host.close()
	reopened := sign_ins(scope, person, grant)!
	defer {
		reopened.forget(d.flow, d.thing, '', saved.token) or {}
		reopened.close()
	}
	assert saved.token.len == 64
	for denied in [host, sign_ins(scope, model.sha('leo'), grant)!,
		sign_ins(scope + '-other', person, grant)!] {
		if _ := denied.with_credential(d.flow, d.thing, '', saved.token, unexpected_use) {
			assert false
		}
		denied.close()
	}
	if _ := reopened.with_credential('another', d.thing, '', saved.token, unexpected_use) {
		assert false
	}
	if _ := reopened.with_credential(d.flow, 'another', '', saved.token, unexpected_use) {
		assert false
	}
	if _ := reopened.with_credential(d.flow, d.thing, 'other', saved.token, unexpected_use) {
		assert false
	}
	reopened.with_credential(d.flow, d.thing, '', saved.token, fn [payload] (bytes []u8) ! {
		assert bytes == payload
	})!
	reopened.forget(d.flow, d.thing, '', saved.token)!
	if _ := reopened.with_credential(d.flow, d.thing, '', saved.token, unexpected_use) {
		assert false
	}
}
