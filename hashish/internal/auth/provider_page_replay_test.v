module auth

// Isolated local provider for the pinned browser comparison. The
// production page renders and processes every action. Only this test
// file knows the probe flows, account, device and pasted fixture.
import crypto.rand as secure
import hashish.internal.model
import io
import json2
import net
import net.http
import os
import time

const probe_login = 'roam-test-redirect-probe.login'
const probe_return = 'roam-test-redirect-probe.flow'

struct ProbeCommand {
	op      string
	flow    string
	methods []string
	style   string = 'button'
	attempt string
}

fn finish_probe(host SignIns, attempt string, redirect OAuthRedirect) {
	address := redirect.address() or { return }
	if address.contains('code=from-browser&') {
		host.finish(attempt, '{"caught":true}'.bytes()) or {}
	} else {
		host.cancel(attempt)
	}
}

fn provider_probe(returns OAuthReturns, action ProviderAction) !ProviderStep {
	if action.question != '' {
		if action.question == 'manual_code' {
			if action.value != 'http://localhost:1/callback?code=pasted'.bytes() {
				return error('synthetic refusal')
			}
			action.finish(json2.encode({
				'pasted': action.value.bytestr()
			}).bytes())!
		} else {
			action.finish('{"synthetic":true}'.bytes())!
		}
		return ProviderStep{}
	}
	if action.method in ['loopback', 'any', 'exact'] {
		state := secure.bytes(32)!.hex()
		choice := action.host.redirect(action.attempt, returns, action.page, action.method, '', state, chan int{})!
		if redirect := choice.caught {
			spawn finish_probe(action.host, action.attempt, redirect)
			return ProviderStep{ url: 'https://provider.invalid/authorize?redirect_uri=' + redirect.uri + '&state=' + state }
		}
		action.finish('{"caught":false}'.bytes())!
		return ProviderStep{}
	}
	if action.method == 'device' || action.option == 'device' {
		return ProviderStep{ device: 'PROB-E123', verification: 'https://provider.invalid/device' }
	}
	if action.method == 'key' {
		return ProviderStep{ question: 'secret', label: 'API key' }
	}
	if action.method == 'plain' {
		return ProviderStep{
			question: 'select'
			label:    'Which one?'
			choices:  [
				ProviderOption{'one', 'One'},
				ProviderOption{'two', 'Two'},
			]
		}
	}
	return ProviderStep{
		url:          'https://provider.invalid/login'
		question:     'manual_code'
		label:        'Paste the address'
		alternatives: [ProviderOption{'device', 'Sign in with device code (when signing in from another device)'}]
	}
}

fn probe_config(page string, c ProbeCommand) !ProviderForm {
	all := if c.flow == probe_login {
		[ProviderMethod{'oauth', 'Browser', true}, ProviderMethod{'plain', 'Plain', false},
			ProviderMethod{'key', 'API key', false}, ProviderMethod{'device', 'Device', true}]
	} else if c.flow == probe_return {
		[ProviderMethod{'loopback', 'Loopback', false}, ProviderMethod{'any', 'Any', false},
			ProviderMethod{'exact', 'Exact', false}]
	} else {
		return error('unknown probe')
	}
	return ProviderForm{
		page:    page
		name:    'Test provider'
		flow:    c.flow
		methods: all.filter(c.methods.len == 0 || it.id in c.methods)
		origins: ['https://provider.invalid']
		style:   c.style
	}
}

fn send_probe(mut conn net.TcpConn, page ProviderPage, returns OAuthReturns, origin string, key string) ! {
	defer { conn.close() or {} }
	conn.set_read_deadline(time.now().add(4 * time.second))
	mut reader := io.new_buffered_reader(reader: &conn)
	defer { reader.free() }
	request := http.parse_request_with_body_limit(mut reader, 32768)!
	mut response := http.new_response(status: .forbidden)
	if request.url.starts_with(oauth_callback_path + '?') && request.header.values(.host) == [origin.all_after('://')] {
		reply := returns.callback(request.method.str(), origin, request.url)
		mut header := http.new_header()
		header.add_custom_map(reply.headers)!
		response = http.new_response(
			status: if reply.status == 200 { .ok } else { .bad_request }
			header: header
			body:   reply.body
		)
	} else if request.header.custom_values('X-Test-Client') == [key] {
		response = page.respond(request)
	}
	response.header.add(.connection, 'close')
	conn.set_write_deadline(time.now().add(4 * time.second))
	conn.write(response.bytes())!
}

fn serve_probe(mut listener net.TcpListener, page ProviderPage, returns OAuthReturns, origin string, key string, stop chan int) {
	listener.set_accept_timeout(100 * time.millisecond)
	for !stop.closed {
		mut conn := listener.accept() or {
			if err.code() == net.err_timed_out.code() { continue }
			break
		}
		send_probe(mut conn, page, returns, origin, key) or {}
	}
}

fn test_pinned_provider_pages_in_chromium() ! {
	if os.getenv('HASHISH_PROVIDER_PAGE_REPLAY') != '1' { return }
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	defer { listener.close() or {} }
	origin := 'http://' + listener.addr()!.str()
	key := secure.bytes(32)!.hex()
	person := model.sha('synthetic')
	host := sign_ins('local', person, fn (_ string, _ string, _ string, _ string, _ string) i64 {
		return 1
	})!
	returns := oauth_returns()
	defer {
		host.close()
		returns.close()
	}
	println(json2.encode({
		'origin': origin
		'key':    key
		'path':   provider_page_path
	}))
	mut opened := false
	mut workers := []thread{}
	stop := chan int{}
	for {
		line := os.get_raw_line()
		if line == '' { break }
		c := json2.decode[ProbeCommand](line, strict: true)!
		match c.op {
			'open' {
				assert !opened
				page := host.provider_page(probe_config(origin, c)!, fn [returns] (action ProviderAction) !ProviderStep {
					return provider_probe(returns, action)!
				})!
				workers << spawn serve_probe(mut listener, page, returns, origin, key, stop)
				opened = true
			}
			'elsewhere' {
				id := host.start(probe_return, 'exact', '', '')!
				host.finish(id, '{"caught":false}'.bytes())!
			}
			'current' {
				s := host.state
				s.gate.lock()
				if entry := s.entries[s.current] {
					println(json2.encode({
						'attempt': entry.id
						'method':  entry.method
						'status':  if entry.done { 'done' } else { 'working' }
					}))
				} else {
					println('null')
				}
				s.gate.unlock()
				continue
			}
			'adopt' {
				assert c.flow == probe_login
				d := SignInDestination{person, c.attempt, c.flow, 'synthetic', '', 'unbound'}
				claim, raw := host.take(d)!
				host.cancel(claim.id)
				assert raw.bytestr() == '{"pasted":"http://localhost:1/callback?code=pasted"}'
				println(raw.bytestr())
				continue
			}
			else { return error('unexpected probe action') }
		}
		println('{}')
	}
	stop.close()
	if opened { workers.wait() }
}
