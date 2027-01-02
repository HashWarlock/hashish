module auth

// Private pipe for scripts/vroom-sign-in-conformance.mjs. Only synthetic
// provider values cross this pipe. There is no access to the OS vault.
import hashish.internal.model
import io
import json2
import net
import os
import time

struct SignInReplay {
	op        string
	origin    string
	method    string
	kind      string
	path      string
	state     string
	query     string
	working   bool
	waiting   bool
	prompt    string
	address   string
	alternate bool
	others    []string
	flow      string
	thing     string
	person    string
	binding   string
	attempt   string
	value     string
	metadata  string
	token     string
}

@[heap]
struct ReplayStore {
mut:
	rows map[string]string
}

fn replay_host(mut store ReplayStore) !SignIns {
	vault := SignInVault{
		put:   fn [mut store] (scope string, bytes []u8) !string {
			token := (store.rows.len + 1).str()
			store.rows[scope + token] = bytes.bytestr()
			return token
		}
		read:  fn [store] (scope string, token string) ![]u8 {
			value := store.rows[scope + token] or { return error('not found') }
			return value.bytes()
		}
		erase: fn [mut store] (scope string, token string) ! {
			store.rows.delete(scope + token)
		}
	}
	return new_sign_ins('synthetic', model.sha('ann'), fn (_ string, _ string, _ string, _ string, _ string) i64 {
		return 1
	}, sign_in_clock, vault)!
}

fn replay_prepare(raw []u8) !PreparedCredential {
	println(json2.encode({
		'prepare': raw.bytestr()
	}))
	next := json2.decode[SignInReplay](os.get_raw_line(), strict: true)!
	if next.op != 'prepare' { return error('bad preparation') }
	return PreparedCredential{ value: next.value.bytes(), metadata: next.metadata }
}

fn replay_callback(mut listener net.TcpListener, returns OAuthReturns) ! {
	mut socket := listener.accept()!
	defer { socket.close() or {} }
	socket.set_read_deadline(time.now().add(5 * time.second))
	mut reader := io.new_buffered_reader(reader: socket)
	defer { reader.free() }
	reply := returns.callback_http('http://' + listener.addr()!.str(), mut reader)
	socket.set_write_deadline(time.now().add(5 * time.second))
	socket.write(reply.bytes())!
}

fn replay_gateway(request OAuthRequest) !OAuthResponse {
	println(json2.encode({
		'request': request.url
		'form':    request.form
	}))
	reply := json2.decode[SignInReplay](os.get_raw_line(), strict: true)!
	if reply.op != 'gateway' { return error('missing synthetic reply') }
	return oauth_decode_response(0, 0, reply.value)!
}

fn replay_radius(mut listener net.TcpListener, host SignIns, returns OAuthReturns, gateway string) ! {
	local, _ := caught_origin(gateway)
	assert local
	service := RadiusService{ gateway: gateway, authority: gateway, request: replay_gateway }
	login := host.begin_radius(returns, 'http://' + listener.addr()!.str(), 'provider', service)!
	println(json2.encode({
		'url':     login.url
		'attempt': login.attempt
	}))
	trigger := json2.decode[SignInReplay](os.get_raw_line(), strict: true)!
	assert trigger.op == 'http'
	replay_callback(mut listener, returns)!
	println('{}')
	finish := json2.decode[SignInReplay](os.get_raw_line(), strict: true)!
	assert finish.op == 'exchange' && finish.attempt == login.attempt
	login.complete()!
	d := SignInDestination{model.sha('ann'), login.attempt, radius_flow, 'provider', gateway, 'thing'}
	claim, raw := host.take(d)!
	host.cancel(claim.id)
	println(raw.bytestr())
}

fn test_pinned_sign_in_actions() ! {
	if os.getenv('HASHISH_SIGN_IN_REPLAY') != '1' { return }
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	defer { listener.close() or {} }
	listener.set_accept_timeout(10 * time.second)
	port := listener.addr()!.str().all_after(':')
	println(json2.encode({
		'port': port
	}))
	mut store := &ReplayStore{}
	mut host := replay_host(mut store)!
	mut returns := oauth_returns()
	mut choice := RedirectChoice{}
	mut flow := chan int{}
	mut lifetime := chan int{}
	mut latest := ''
	for {
		line := os.get_raw_line()
		if line == '' { break }
		c := json2.decode[SignInReplay](line, strict: true)!
		match c.op {
			'reset' {
				host.close()
				returns.close()
				returns = oauth_returns()
				store = &ReplayStore{}
				host = replay_host(mut store)!
				choice = RedirectChoice{}
				latest = ''
			}
			'need' {
				need := sign_in_need(c.origin, c.working, c.waiting, c.prompt, c.address, c.alternate, c.others)!
				println(json2.encode(need))
				continue
			}
			'catch' {
				flow = chan int{}
				lifetime = chan int{}
				choice = returns.catch_redirect(c.origin, c.kind, c.path, c.state, flow, lifetime)!
				if redirect := choice.caught {
					println(json2.encode({
						'uri': redirect.uri
					}))
				} else {
					println('{}')
				}
				continue
			}
			'stop' {
				if c.kind == 'flow' { flow.close() } else { lifetime.close() }
			}
			'receive' {
				println(json2.encode(returns.receive('GET', c.origin, c.path, c.query)))
				continue
			}
			'wait' {
				redirect := choice.caught or { return error('missing redirect') }
				println(json2.encode(redirect.address() or { 'ended' }))
				continue
			}
			'radius' {
				replay_radius(mut listener, host, returns, c.origin)!
				continue
			}
			'start' {
				assert c.origin in ['', 'http://127.0.0.1:' + port, 'http://localhost:' + port,
					'https://pi.example.test']
				latest = host.start(c.flow, c.method, '', '')!
				flow = chan int{}
				choice = host.redirect(latest, returns, c.origin, c.kind, c.path, c.state, flow)!
				uri := if redirect := choice.caught { redirect.uri } else { '' }
				println(json2.encode({
					'attempt': latest
					'uri':     uri
					'state':   c.state
				}))
				continue
			}
			'adopted' {
				assert latest == c.attempt
				// The probe, like Pi's synthetic provider, returns a transient
				// address. Exercise actual completion and one-time adoption.
				value := if redirect := choice.caught {
					json2.encode({
						'address': redirect.address()!
					})
				} else {
					'{"caught":false}'
				}
				host.finish(latest, value.bytes())!
				d := SignInDestination{model.sha('ann'), latest, c.flow, 'probe', '', 'unbound'}
				claim, raw := host.take(d)!
				host.cancel(claim.id)
				println(raw.bytestr())
				continue
			}
			'cancel' { host.cancel(c.attempt) }
			'http' { replay_callback(mut listener, returns)! }
			'finish', 'hold' {
				id := if c.op == 'hold' {
					host.hold(c.flow, c.value.bytes())!
				} else {
					host.start(c.flow, c.method, c.thing, '')!
				}
				if c.op == 'finish' { host.finish(id, c.value.bytes())! }
				current := host.state.entries[id] or { return error('lost attempt') }
				assert current.done
				println(json2.encode({
					'attempt': id
					'status':  'done'
				}))
				continue
			}
			'save' {
				d := SignInDestination{model.sha(c.person), c.attempt, c.flow, c.thing, '', c.binding}
				saved := host.save(d, replay_prepare) or {
					assert err.msg() in [no_attempt, credential_too_large]
					println(json2.encode({
						'refused': if err.msg() == no_attempt { 'noAttempt' } else { err.msg() }
					}))
					continue
				}
				println(json2.encode({
					'token':    saved.token
					'metadata': saved.metadata
				}))
				continue
			}
			'bindings' {
				scope := host.state.slot(c.flow, c.thing, '')!
				println(json2.encode(store.rows.keys().filter(it.starts_with(scope)).map(it[scope.len..])))
				continue
			}
			'read' {
				host.with_credential(c.flow, c.thing, '', c.token, fn (bytes []u8) ! {
					println(json2.encode(bytes.bytestr()))
				})!
				continue
			}
			else { return error('unknown test action') }
		}
		println('{}')
	}
	host.close()
	returns.close()
}
