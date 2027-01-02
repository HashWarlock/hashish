module roomsecrets

import crypto.sha256
import hashish.internal.contracts
import encoding.base64
import encoding.hex
import hashish.internal.model { field, str_field, parse_json }
import json2
import os

fn test_selection_requires_registered_keys() ! {
	a := Registration{'1'.repeat(64), '2'.repeat(64)}
	b := Registration{'3'.repeat(64), '4'.repeat(64)}
	s := Selection{ primary: a }
	assert s.checked()! == s
	target := s.advance(1, Registration{ vault: b.vault }, false)!
	assert target.role(b.vault) == 3
	if _ := target.key_for(b.vault) {
		assert false
	}
	if _ := target.advance(3, Registration{}, false) {
		assert false
	}
	ready := target.advance(2, b, false)!
	active := ready.advance(3, Registration{}, false)!
	assert active.key_for(a.vault)! == a
	if _ := active.advance(5, Registration{}, false) {
		assert false
	}
	assert active.advance(5, Registration{}, true)!.role(a.vault) == 0
	for bad in [Selection{}, Selection{0, a, b}, Selection{1, a, b}, Selection{2, a, a},
		Selection{3, a, Registration{b.vault, a.fingerprint}}, Selection{4, a, b}] {
		if _ := bad.checked() {
			assert false
		}
	}
}

fn examples() !map[string]json2.Any {
	path := os.join_path(os.dir(@FILE), 'testdata', 'pi-secrets.json')
	fixture := parse_json(os.read_file(path)!)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(fixture, 'tests').as_array().len == 10
	return fixture
}

fn test_pinned_vault_selection_position_and_registration() ! {
	a := Registration{'1'.repeat(64), '2'.repeat(64)}
	b := Registration{'3'.repeat(64), '4'.repeat(64)}
	blank := Registration{}
	states := [Selection{0, a, blank}, Selection{1, a, Registration{ vault: b.vault }},
		Selection{2, a, b}, Selection{3, a, b}]
	transitions := field(examples()!, 'transitions').as_array()
	assert transitions.len == 4
	for i, state in states {
		expected := transitions[i].as_map()
		pos := field(expected, 'position').as_map()
		assert state.position() == Position{str_field(pos, 'kind'), str_field(pos, 'primary'), str_field(pos, 'target'), str_field(pos, 'source')}
		for k, vault in [a.vault, b.vault, '5'.repeat(64)] {
			assert state.role(vault) == field(expected, 'roles').as_array()[k].str().int()
		}
		commands := [1, 2, 3, 4, 5, 1, 2, 2]
		args := [Registration{ vault: b.vault }, b, blank, blank, blank,
			Registration{ vault: a.vault }, Registration{b.vault, a.fingerprint},
			Registration{a.vault, b.fingerprint}]
		for k, command in commands {
			want := field(expected, 'next').as_array()[k].str().int()
			result := state.advance(command, args[k], true) or {
				assert want == -1
				continue
			}
			assert result.stage == want
		}
	}
}

fn test_pinned_value_and_sealed_interoperability() ! {
	pin := examples()!
	key := []u8{len: 32, init: u8(index + 1)}
	row := field(pin, 'binding').as_map()
	binding := Binding{str_field(row, 'token'), str_field(row, 'thing')}
	reg := Registration{str_field(row, 'vault'), sha256.sum(key).hex()}
	vectors := field(pin, 'vectors').as_array()
	assert vectors.len == 3
	for example in vectors {
		pair := example.as_map()
		plain := hex.decode(str_field(pair, 'value'))!
		for kind in ['row', 'sealed'] {
			wire := field(pair, kind).as_map()
			given := Sealed{reg.vault, reg.fingerprint, str_field(wire, 'nonce'), str_field(wire, 'ciphertext'), str_field(wire, 'tag')}
			b := if kind == 'row' { binding } else { Binding{} }
			assert given.open(b, key)! == plain
			assert encrypt(reg, b, plain, key, base64.decode_strict(given.nonce)!)! == given
			if _ := given.open(if kind == 'row' { Binding{} } else { binding }, key) {
				assert false
			}
			if _ := (Sealed{ ...given, vault: '9'.repeat(64) }).open(b, key) {
				assert false
			}
			for broken in [Sealed{ ...given, tag: 'A'.repeat(24) },
				Sealed{ ...given, nonce: 'A'.repeat(16) }, Sealed{ ...given, ciphertext: 'QQ==' },
				Sealed{ ...given, ciphertext: 'A'.repeat(87388) },
				Sealed{ ...given, ciphertext: 'AB==' }, Sealed{ ...given, tag: '!'.repeat(24) }] {
				if _ := broken.open(b, key) {
					assert false
				} else {
					assert value_damaged(err)
				}
			}
			if kind == 'row' {
				for wrong in [Binding{binding.token, 'other'}, Binding{'another', binding.thing}] {
					if _ := given.open(wrong, key) {
						assert false
					}
				}
			}
		}
	}
}

fn test_secret_error_classification_is_typed() {
	for name in [missing, damaged, key_missing, denied, failed] {
		assert value_unavailable(refusal(name)) == (name != failed)
		assert value_damaged(refusal(name)) == (name == damaged)
		assert !value_unavailable(error(name))
		assert !value_damaged(error(name))
	}
}

fn test_pinned_owner_decisions() ! {
	cases := field(examples()!, 'settingsCases').as_array()
	assert cases.len == 16
	for sample in cases {
		row := sample.as_map()
		stage := field(row, 'stage').str().int()
		kind := str_field(row, 'kind')
		action := contracts.vault_settings_action(stage, kind != 'stale', kind in [
			'start',
			'stale',
		], kind == 'resume', kind == 'cancel')
		answer := match action {
			-2 { 'pi.secrets.vault-changed' }
			-1 { 'pi.secrets.migration-failed' }
			0 { 'cancel' }
			1 { 'prepare,switch,finish' }
			else { 'finish' }
		}
		assert answer == str_field(row, 'result')
	}
}
