module auth

import hashish.internal.model
import json2
import net.http
import time

fn page_fixture() !SignIns {
	return sign_ins('shop', model.sha('synthetic'), fn (_ string, _ string, method string, _ string, _ string) i64 {
		if method == 'blocked' { return 0 }
		return 7
	})!
}

fn key_form() ProviderForm {
	return ProviderForm{
		page:    'https://vroom.test'
		name:    'Test <provider>'
		flow:    'catalog'
		thing:   'thing'
		target:  'first'
		methods: [ProviderMethod{'key', 'API key', false}, ProviderMethod{'blocked', 'Hidden', true}]
		origins: ['https://identity.test']
	}
}

fn key_handler(action ProviderAction) !ProviderStep {
	if action.question == '' {
		return ProviderStep{ question: 'secret', label: 'Key <name>', notice: '<script>bad()</script>' }
	}
	if action.value != 'demo'.bytes() { return error('secret response') }
	action.finish('{"private":"only-for-the-host"}'.bytes())!
	return ProviderStep{}
}

fn (p ProviderPage) act(frame ProviderFrame, op string, item string, value string) !ProviderFrame {
	return p.exchange(ProviderEvent{op, item, value, frame.turn, frame.version})!
}

fn (p ProviderPage) until_markup(want string) !ProviderFrame {
	for _ in 0 .. 300 {
		frame := p.exchange(ProviderEvent{ op: 'status' })!
		if frame.markup.contains(want) { return frame }
		time.sleep(5 * time.millisecond)
	}
	return error('provider did not enter the expected state')
}

fn (p ProviderPage) mount_fixture() !ProviderFrame {
	return p.exchange(ProviderEvent{ op: 'mount' })!
}

fn test_render_refusal_recovery_and_one_time_adoption() ! {
	host := page_fixture()!
	defer { host.close() }
	page := host.provider_page(key_form(), key_handler)!
	defer { page.close() }
	before := page.mount_fixture()!
	assert !before.markup.contains('Hidden')
	assert host.state.current == ''
	if _ := page.act(before, 'pick', 'blocked', '') {
		assert false
	}
	page.act(before, 'press', '', '')!
	key := page.until_markup('type="password"')!
	assert key.markup.contains('Key &lt;name&gt;') && key.markup.contains('&lt;script&gt;') && !key.markup.contains('<script>')
	if _ := page.act(before, 'answer', '', 'demo') {
		assert false
	}
	page.act(key, 'answer', '', 'wrong')!
	refused := page.until_markup('data-error-line')!
	assert !refused.markup.contains('secret response') && !refused.markup.contains('wrong')
	if _ := page.act(key, 'answer', '', 'demo') {
		assert false
	}
	page.act(refused, 'answer', '', 'demo')!
	done := page.until_markup('data-providers-done')!
	assert !json2.encode(done).contains('only-for-the-host')
	id := page.completed() or { return error('expected adopted attempt') }
	d := SignInDestination{model.sha('synthetic'), id, 'catalog', 'thing', 'first', 'thing'}
	claim, raw := host.take(d)!
	assert raw == '{"private":"only-for-the-host"}'.bytes()
	assert page.completed() == none
	if _, _ := host.take(d) {
		assert false
	}
	host.cancel(claim.id)
}

fn test_scope_matching_fresh_consent_and_cleanup() ! {
	host := page_fixture()!
	defer { host.close() }
	config := key_form()
	original := host.provider_page(config, key_handler)!
	initial := original.mount_fixture()!
	original.act(initial, 'press', '', '')!
	original.until_markup('data-providers-prompt')!
	old := host.state.current
	for other in [ProviderForm{ ...config, flow: 'other' },
		ProviderForm{ ...config, thing: 'different' }, ProviderForm{ ...config, target: 'another' },
		ProviderForm{ ...config, started_here: true },
		ProviderForm{ ...config, methods: [ProviderMethod{'browser', 'Browser', true}] }] {
		page := host.provider_page(other, key_handler)!
		assert page.mount_fixture()!.markup.contains('data-providers-start')
		page.close()
		assert host.state.current == old
	}
	resumed := host.provider_page(config, key_handler)!
	assert resumed.mount_fixture()!.markup.contains('data-providers-prompt')
	fresh := host.provider_page(ProviderForm{ ...config, started_here: true }, key_handler)!
	fresh.act(fresh.mount_fixture()!, 'press', '', '')!
	next := fresh.until_markup('data-providers-prompt')!
	now := host.state.current
	assert now != old
	original.close()
	resumed.close()
	assert host.state.current == now
	fresh.act(next, 'cancel', '', '')!
	assert host.state.current == ''
	fresh.close()
}

fn test_cancel_during_answer_and_second_submission() ! {
	host := page_fixture()!
	defer { host.close() }
	entered := chan int{cap: 1}
	release := chan int{cap: 1}
	retired := chan bool{cap: 1}
	page := host.provider_page(key_form(), fn [entered, release, retired] (action ProviderAction) !ProviderStep {
		if action.question == '' { return ProviderStep{ question: 'secret', label: 'API key' } }
		entered <- 1
		_ := <-release
		if _ := action.finish('{"late":true}'.bytes()) {
			retired <- false
		} else {
			retired <- action.stopped.closed
		}
		return ProviderStep{}
	})!
	page.act(page.mount_fixture()!, 'press', '', '')!
	key := page.until_markup('data-providers-prompt')!
	wait := page.act(key, 'answer', '', 'demo')!
	first_answer := <-entered
	assert first_answer == 1
	if _ := page.act(wait, 'answer', '', 'second') {
		assert false
	}
	cancelled := page.act(key, 'cancel', '', '')!
	assert cancelled.markup.contains('data-providers-start')
	release <- 1
	was_cancelled := <-retired
	assert was_cancelled
	assert page.completed() == none && host.state.entries.len == 0
	page.close()
}

fn test_cancel_closes_slow_start_and_cannot_clobber_a_replacement() ! {
	host := page_fixture()!
	defer { host.close() }
	waiting := chan bool{cap: 2}
	page := host.provider_page(key_form(), fn [waiting] (action ProviderAction) !ProviderStep {
		_ := <-action.stopped
		waiting <- true
		return ProviderStep{ url: 'https://identity.test/late' }
	})!
	first := page.act(page.mount_fixture()!, 'press', '', '')!
	rest := page.act(first, 'cancel', '', '')!
	first_wait := <-waiting
	assert first_wait
	page.act(rest, 'press', '', '')!
	if _ := page.act(first, 'cancel', '', '') {
		assert false
	}
	assert host.state.current != ''
	page.close()
	second_wait := <-waiting
	assert second_wait
	assert host.state.current == ''
}

fn test_only_the_approved_form_can_change_a_sign_in() ! {
	host := page_fixture()!
	defer { host.close() }
	page := host.provider_page(key_form(), key_handler)!
	defer { page.close() }
	mut req := http.Request{ url: provider_page_path }
	req.add_header(.host, 'vroom.test')
	html := page.respond(req)
	assert html.status_code == 200 && html.header.values(.cache_control) == ['no-store']
	assert html.body.contains('Test &lt;provider&gt;')
	assert !html.body.contains('Test <provider>')
	assert html.header.custom_values('Content-Security-Policy')[0].contains(form_hash(provider_bridge))
	key := html.body.all_after('data-key="').all_before('"')
	assert key.len == 64
	other := host.provider_page(key_form(), key_handler)!
	defer { other.close() }
	for bad in ['foreign', 'missing', 'duplicate', 'wrong', 'mime', 'path', 'size', 'json', 'identity',
		'shadow', 'ok'] {
		mut post := http.Request{
			url:    if bad == 'path' {
				provider_page_path + '?flow=test'
			} else {
				provider_page_path
			}
			method: .post
			data:   match bad {
				'size' { 'x'.repeat(32769) }
				'json' { '{' }
				'identity' { '{"op":"mount","person":"other"}' }
				'shadow' { '{"op":"mount","op":"press"}' }
				else { '{"op":"mount"}' }
			}
		}
		post.add_header(.host, 'vroom.test')
		post.add_header(.origin, if bad == 'foreign' {
			'https://evil.test'
		} else {
			'https://vroom.test'
		})
		post.add_header(.content_type, if bad == 'mime' { 'text/plain' } else { 'application/json' })
		if bad != 'missing' {
			post.add_custom_header('X-Vroom-Form', if bad == 'wrong' { '0'.repeat(64) } else { key })!
		}
		if bad == 'duplicate' { post.add_custom_header('X-Vroom-Form', key)! }
		if bad == 'ok' {
			assert other.respond(post).status_code == 403
		}
		response := page.respond(post)
		expect := if bad == 'ok' {
			200
		} else if bad in ['identity', 'json', 'shadow'] {
			400
		} else {
			403
		}
		assert response.status_code == expect, bad
		assert !response.body.contains(key)
		assert host.state.current == ''
	}
}

fn test_paste_scoping_and_device_choice() ! {
	back := 'http://localhost:53692/callback'
	for value in [back + '?code=abc&state=xyz', 'code=abc&state=xyz', 'abc#xyz', '?code=abc&state=xyz'] {
		assert provider_paste(value, back)! == back + '?code=abc&state=xyz'
	}
	assert provider_paste(' abc ', back)! == back + '?code=abc'
	assert provider_paste('one+two#xyz', back)! == back + '?code=one%2Btwo&state=xyz'
	if _ := provider_paste('https://other.test/?code=abc', back) {
		assert false
	}
	host := page_fixture()!
	defer { host.close() }
	page := host.provider_page(key_form(), fn [back] (_ ProviderAction) !ProviderStep {
		return ProviderStep{ question: 'manual_code', url: 'https://identity.test/login', return_to: back }
	})!
	page.act(page.mount_fixture()!, 'press', '', '')!
	ask := page.until_markup('data-providers-question')!
	assert ask.markup.contains('localhost:53692')
	assert !ask.markup.contains('data-providers-doesnt-work')
	page.close()
}

fn test_untrusted_address_and_malformed_configuration_fail_closed() ! {
	host := page_fixture()!
	defer { host.close() }
	c := key_form()
	for bad in [ProviderForm{ ...c, page: 'http://vroom.test:8788' },
		ProviderForm{ ...c, origins: ['https://identity.test/path'] },
		ProviderForm{ ...c, methods: [c.methods[1]] },
		ProviderForm{ ...c, methods: [c.methods[0], c.methods[0]] }] {
		if _ := host.provider_page(bad, key_handler) {
			assert false
		}
	}
	for url in ['javascript:alert(1)', 'http://identity.test/login',
		'https://identity.test.evil.test/login', 'https://user@identity.test/login',
		'https://identity.test//evil.test', 'https://identity.test/a#frag'] {
		page := host.provider_page(c, fn [url] (_ ProviderAction) !ProviderStep {
			return ProviderStep{ url: url }
		})!
		page.act(page.mount_fixture()!, 'press', '', '')!
		error_view := page.until_markup('data-providers-retry')!
		assert error_view.tab == 2 && error_view.address == '' && !error_view.markup.contains(url)
		page.close()
	}
}

fn test_radius_form_callback_success_denial_and_off_origin_discovery() ! {
	host := page_fixture()!
	defer { host.close() }
	returns := oauth_returns()
	defer { returns.close() }
	origin := 'http://localhost:8765'
	for mode in ['ok', 'denial', 'unapproved'] {
		service := RadiusService{
			gateway:   'https://gateway.test'
			authority: 'https://login.test'
			request:   fn [mode] (r OAuthRequest) !OAuthResponse {
				if r.url.ends_with('/token') {
					assert mode == 'ok'
					assert r.form.contains('code=demo')
					return oauth_decode_response(0, 0, '{"access_token":"fixture","refresh_token":"refresh","expires_in":3600}\n200')!
				}
				if mode == 'unapproved' {
					return oauth_decode_response(0, 0, '{"authorizationEndpoint":"https://wrong.test/login"}\n200')!
				}
				return oauth_decode_response(0, 0, '{"authorizationEndpoint":"https://login.test/login"}\n200')!
			}
		}
		page := host.radius_form(returns, origin, 'account', service)!
		page.act(page.mount_fixture()!, 'press', '', '')!
		if mode != 'unapproved' {
			opened := page.until_markup('data-providers-open')!
			assert opened.address.starts_with('https://login.test/login?')
			query := if mode == 'ok' { '&code=demo' } else { '&error=access_denied' }
			assert returns.callback('GET', origin, oauth_callback_path + '?state=' + opened.address.all_after('&state=') + query).status == 200
		}
		if mode == 'ok' {
			done := page.until_markup('data-providers-done')!
			assert !json2.encode(done).contains('fixture')
			assert page.completed() != none
			host.cancel(done.done)
		} else {
			refused := page.until_markup('data-providers-retry')!
			assert refused.address == '' && !refused.markup.contains('wrong.test')
		}
		page.close()
	}
}

fn test_code_prompts_translate_and_keep_private_values_out_of_the_response() ! {
	host := page_fixture()!
	defer { host.close() }
	page := host.provider_page(key_form(), fn (action ProviderAction) !ProviderStep {
		if action.question != '' {
			if action.value == 'confidential'.bytes() { return error('OAuth state mismatch') }
			return error('unexpected value')
		}
		return ProviderStep{
			url:         'https://identity.test/login'
			question:    'manual_code'
			return_to:   'http://localhost:53692/callback'
			notice:      code_note
			label:       'Paste the code Anthropic shows after you sign in:'
			placeholder: 'unsupported example'
		}
	})!
	defer { page.close() }
	page.act(page.mount_fixture()!, 'press', '', '')!
	offer := page.until_markup('data-providers-doesnt-work')!
	code := page.act(offer, 'help', '', '')!
	assert code.markup.contains('paste the code Test &lt;provider&gt; shows')
	assert !code.markup.contains('Anthropic') && !code.markup.contains('unsupported example')
	page.act(code, 'answer', '', 'confidential')!
	refusal := page.until_markup('data-error-line')!
	assert refusal.markup.contains('That code is from an earlier attempt')
	assert !json2.encode(refusal).contains('confidential')
}

fn test_retry_follows_the_reviewed_provider_instruction() ! {
	for repeat in [false, true] {
		host := page_fixture()!
		steps := chan string{cap: 3}
		page := host.provider_page(key_form(), fn [steps, repeat] (action ProviderAction) !ProviderStep {
			steps <- action.option
			if action.option != '' {
				if repeat { return error('Device flow failed: expired_token: privatecredential') }
				return error('503 Bad Gateway: {"refresh_token":"privatecredential"}')
			}
			return ProviderStep{
				url:          'https://identity.test/login'
				alternatives: [ProviderOption{'second', 'Sign in with device code (when signing in from another device)'}]
			}
		})!
		page.act(page.mount_fixture()!, 'press', '', '')!
		offer := page.until_markup('data-providers-doesnt-work')!
		help := page.act(offer, 'help', '', '')!
		assert help.markup.contains('Use a code on another device')
		page.act(help, 'other', 'second', '')!
		failed := page.until_markup('data-providers-retry')!
		assert !json2.encode(failed).contains('privatecredential') && !failed.markup.contains('refresh_token')
		assert failed.markup.contains(if repeat {
			'The code ran out'
		} else {
			'finish. Try signing in again.'
		})
		page.act(failed, 'retry', '', '')!
		first := <-steps
		second := <-steps
		again := <-steps
		assert first == '' && second == 'second'
		assert again == if repeat { 'second' } else { '' }
		page.close()
		host.close()
	}
}

@[heap]
struct PageEpoch {
mut:
	current i64 = 1
}

fn test_revoked_page_retires_the_provider_and_cannot_be_reopened() ! {
	mut grant := &PageEpoch{}
	host := sign_ins('shop', model.sha('synthetic'), fn [grant] (_ string, _ string, _ string, _ string, _ string) i64 {
		return grant.current
	})!
	defer { host.close() }
	waiting := chan bool{cap: 1}
	retired := chan bool{cap: 1}
	page := host.provider_page(key_form(), fn [waiting, retired] (action ProviderAction) !ProviderStep {
		waiting <- true
		_ := <-action.stopped
		action.finish('{"example":"discard"}'.bytes()) or {
			retired <- true
			return ProviderStep{}
		}
		retired <- false
		return ProviderStep{}
	})!
	defer { page.close() }
	page.act(page.mount_fixture()!, 'press', '', '')!
	started := <-waiting
	assert started
	grant.current = 0
	mut req := http.Request{ url: provider_page_path }
	req.add_header(.host, 'vroom.test')
	assert page.respond(req).status_code == 403
	stopped := <-retired
	assert stopped && host.state.current == ''
	grant.current = 1
	assert page.respond(req).status_code == 403 && page.completed() == none
}

fn test_status_from_a_retired_action_is_not_a_credential() ! {
	mut grant := &PageEpoch{}
	host := sign_ins('shop', model.sha('synthetic'), fn [grant] (_ string, _ string, _ string, _ string, _ string) i64 {
		return grant.current
	})!
	defer { host.close() }
	signals := chan ProviderSignal{cap: 1}
	config := key_form()
	source := host.provider_page(config, fn [signals] (action ProviderAction) !ProviderStep {
		signals <- action.signal()
		return key_handler(action)!
	})!
	source.act(source.mount_fixture()!, 'press', '', '')!
	prompt := source.until_markup('data-providers-prompt')!
	mark := <-signals
	source.act(prompt, 'cancel', '', '')!
	observer := host.provider_page(config, key_handler)!
	assert observer.observes(mark) && observer.completed() == none
	assert host.state.current == '' && host.state.entries.len == 0
	assert !source.observes(mark)
	for other in [
		ProviderForm{ ...config, started_here: true },
		ProviderForm{ ...config, flow: 'other' },
		ProviderForm{ ...config, target: 'another' },
		ProviderForm{ ...config, thing: 'other' },
		ProviderForm{ ...config, methods: [ProviderMethod{'other', 'Key', false}] },
	] {
		other_view := host.provider_page(other, key_handler)!
		assert !other_view.observes(mark)
		other_view.close()
	}
	other_host := page_fixture()!
	independent := other_host.provider_page(config, key_handler)!
	assert !independent.observes(mark)
	other_host.close()
	observer.act(observer.mount_fixture()!, 'press', '', '')!
	assert !observer.observes(mark)
	observer.close()
	assert !observer.observes(mark)
	peer := host.provider_page(config, key_handler)!
	assert peer.observes(mark)
	grant.current++
	assert !peer.observes(mark)
	assert !host.provider_page(config, key_handler)!.observes(mark)
}

fn test_only_a_generated_http_status_is_available_as_error_detail() ! {
	host := page_fixture()!
	defer { host.close() }
	for status in ['400', '502', '203', 'xyz'] {
		page := host.provider_page(key_form(), fn [status] (_ ProviderAction) !ProviderStep {
			return ProviderStep{
				notice:  'Ask the account owner.'
				failure: 'OpenAI Codex token exchange failed (' + status + '): https://private.example.test/?code=hiddencredential'
			}
		})!
		page.act(page.mount_fixture()!, 'press', '', '')!
		end := page.until_markup('data-providers-retry')!
		assert !json2.encode(end).contains('hiddencredential') && !end.markup.contains('private.example')
		assert end.markup.contains('Ask the account owner.')
		assert end.markup.contains('data-providers-detail') == (status in ['400', '502'])
		assert host.state.entries[host.state.current]!.page.step.failure == ''
		page.close()
	}
}
