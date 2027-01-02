module auth

import json2
import time

struct ReturnReplay {
	revision string
	cases []ReturnCase
}

struct ReturnCase {
	name string
	receivers int
	actions []ReturnOperation
}

struct ReturnOperation {
	op string
	site int
	state string
	url string
	handle int
	aborted bool
	refused bool
	origin string
	path string
	query string
	outcome string
	result AuthorizationCode
}

fn test_pi_oauth_return_scripts() ! {
	fixture := json2.decode[ReturnReplay]($embed_file('@VMODROOT/hashish/internal/auth/testdata/pi-returns.json').to_string(),strict:true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut count := 0
	for plan in fixture.cases {
		mut receivers := []OAuthReturns{}
		for _ in 0 .. plan.receivers { receivers << oauth_returns() }
		mut handles := []OAuthAttempt{}
		mut expected := []AuthorizationCode{}
		mut stops := map[string]chan int{}
		for step in plan.actions {
			count++
			receiver := receivers[step.site]
			match step.op {
				'expect' {
					stop := chan int{}
					if step.aborted { stop.close() }
					if attempt := receiver.expect(step.state,step.url,stop) {
						assert !step.refused && step.handle == handles.len
						handles << attempt
						expected << step.result
						stops[step.state] = stop
					} else { assert step.refused, plan.name }
				}
				'close' { handles[step.handle].close() }
				'receive' {
					if step.aborted {
						stop := stops[step.state] or { return error('Missing signal') }
						if !stop.closed { stop.close() }
					}
					answer := receiver.receive('GET',step.origin,step.path,step.query)
					assert answer == step.outcome, plan.name
				}
				else { assert false }
			}
		}
		for receiver in receivers { receiver.close() }
		for i, handle in handles {
			value := handle.response() or { AuthorizationCode{} }
			assert value == expected[i], plan.name
			assert handle.response() == none
		}
	}
	assert fixture.cases.len == 10 && count == 59
	println('Matched 59 operations from 10 Pi OAuth return tests.')
}

fn test_untrusted_origin_head_query_and_failure_cannot_steal_delivery() ! {
	r := oauth_returns()
	defer { r.close() }
	signal := chan int{}
	for address in ['http://outside.example/code', 'https://user@outside.example/code',
		'http://127.0.0.1:99999/return', 'https://outside.example/?state=x', 'http://127.0.0.1.example:8443/return',
		'https://outside.example/a/../return', 'file:///return', 'https://outside.example/return#ignore'] {
		if _ := r.begin(address, signal) { assert false, address }
	}
	for origin in ['https://trusted.example', 'https://trusted.example:8443','http://127.0.0.1:49152','http://[::1]:49152'] {
		attempt := r.begin(origin + '/return',signal)!
		assert attempt.state.len == 64 && !attempt.str().contains(attempt.state)
		query := 'code=private-sentinel&state=' + attempt.state
		for method in ['POST','HEAD','OPTIONS'] {
			assert r.receive(method, origin, '/return',query) == 'invalid'
		}
		assert r.receive('GET',origin,'/return',query + '&%63ode=extra') == 'invalid'
		assert r.receive('GET',origin,'/return',query + '&bad=%xx') == 'invalid'
		assert r.receive('GET','https://other.example','/return',query + '&origin=' + origin) == 'invalid'
		assert r.receive('GET',origin,'/return',query) == 'received'
		value := attempt.response() or { return error('Missing return') }
		assert value.code == 'private-sentinel' && !value.str().contains(value.code)
		assert attempt.response() == none
	}
}

fn oauth_race(r OAuthReturns, state string) string {
	return r.receive('GET','https://one.example','/callback','code=one&state=' + state)
}

fn test_concurrent_code_delivery_is_single_consumer() ! {
	r := oauth_returns()
	one := r.begin('https://one.example/callback', chan int{})!
	mut peers := []thread string{}
	for _ in 0 .. 8 { peers << spawn oauth_race(r, one.state) }
	result := peers.wait()
	assert result.filter(it == 'received').len == 1
	assert result.filter(it == 'invalid').len == 7
	assert one.response() or { return error('Missing code') }.code == 'one'
	next := r.begin('https://one.example/callback', chan int{})!
	assert next.state != one.state
	r.close()
	r.close()
	assert next.response() == none
	if _ := r.begin('https://one.example/callback', chan int{}) { assert false }
}

fn cancel_pending(stop chan int) {
	time.sleep(10 * time.millisecond)
	stop.close()
}

fn test_abort_releases_a_waiting_receiver() ! {
	r := oauth_returns()
	stop := chan int{}
	attempt := r.begin('https://one.example/callback',stop)!
	timer := time.new_stopwatch()
	thread_id := spawn cancel_pending(stop)
	assert attempt.response() == none
	thread_id.wait()
	assert timer.elapsed() < 2 * time.second
	assert r.registry.pending.len == 0
	assert oauth_race(r,attempt.state) == 'invalid'
}

fn test_browser_paste_cannot_consume_another_attempt() ! {
	returns := oauth_returns()
	defer { returns.close() }
	redirect := 'https://vroom.example.org/x/pi.auth/callback'
	if _ := returns.begin_browser('https://vroom.example.org/elsewhere', chan int{}) { assert false }
	a := returns.begin_browser(redirect, chan int{})!
	b := returns.begin_browser(redirect, chan int{})!
	defer { a.close() }
	defer { b.close() }
	uri := redirect + '?code=synthetic&state=' + b.state
	assert !a.paste(uri)
	assert !b.paste(uri.replace('vroom.', 'elsewhere.'))
	assert !b.paste(uri + '&state=' + b.state)
	assert b.paste(uri)
	assert !b.paste(uri)
	reply := b.response() or { return error('missing answer') }
	assert reply.code == 'synthetic' && reply.state == b.state
	if _ := b.response() { assert false }
	assert returns.receive('GET', 'https://vroom.example.org', oauth_callback_path,
		uri.all_after('?')) == 'invalid'
	a.close()
	assert !a.active()
	assert !a.paste(redirect + '?code=unused&state=' + a.state)
	println('PASS exact browser destination, two attempts, duplicate state, one delivery and close')
}

fn test_browser_cannot_exchange_after_expiry_abort_or_shutdown() ! {
	returns := oauth_returns()
	redirect := 'http://127.0.0.1:8127/x/pi.auth/callback'
	expired := returns.reserve('expired', redirect, chan int{}, chan int{}, time.now().unix())!
	assert !expired.active()
	if _ := expired.response() { assert false }
	signal := chan int{}
	attempt := returns.begin_browser(redirect, signal)!
	assert attempt.paste(redirect + '?code=unused&state=' + attempt.state)
	signal.close()
	assert !attempt.active()
	if _ := attempt.response() { assert false }
	stop := returns.begin_browser(redirect, chan int{})!
	assert stop.paste(redirect + '?code=other&state=' + stop.state)
	returns.close()
	assert !stop.active()
	if _ := stop.response() { assert false }
	println('PASS browser expiry and withdrawal after delivery')
}
