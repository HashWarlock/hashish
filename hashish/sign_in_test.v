module hashish

import hashish.internal.model

fn test_public_sign_in_uses_trusted_context_and_one_shot_callback() ! {
	person := model.sha('synthetic')
	host := vroom_sign_ins('store', person, fn (op string, flow string, method string, item string, target string) i64 {
		if flow == 'provider' && method == 'web' && item == 'catalog' && target == '' && op in [
			'start',
			'save',
		] {
			return 7
		}
		return 0
	})!
	defer { host.close() }
	returns := vroom_oauth_returns()
	defer { returns.close() }
	assert vroom_radius_flow == 'pi.providers.radius'
	if _ := host.radius(returns, 'http://localhost:8080', 'catalog', 'https://gateway.test', 'https://login.test') {
		assert false
	}
	if _ := host.start('provider', 'web', 'private', '') {
		assert false
	}
	id := host.start('provider', 'web', 'catalog', '')!
	origin := 'https://studio.example.test'
	choice := host.redirect(id, returns, origin, 'any', '', 'synthetic-state', chan int{})!
	redirect := choice.caught or { return error('missing redirect') }
	assert redirect.uri == origin + vroom_oauth_callback_path
	need := vroom_sign_in_need(origin, true, true, 'manual_code', redirect.uri, false, [])!
	assert need.paste && need.help && !need.ask
	reply := returns.callback('GET', origin, vroom_oauth_callback_path + '?code=fixture&state=synthetic-state')
	assert reply.status == 200 && !reply.body.contains('fixture')
	assert redirect.address()! == redirect.uri + '?code=fixture&state=synthetic-state'
	// Only a trusted provider can finish after it verifies and exchanges the code.
	host.finish(id, '{"synthetic":true}'.bytes())!
	dest := VroomSignInDestination{person, id, 'provider', 'catalog', '', 'thing'}
	if _ := save_vroom_sign_in(host, dest, fn (raw []u8) !VroomPreparedCredential {
		assert raw == '{"synthetic":true}'.bytes()
		return error('private reason')
	}) {
		assert false
	} else {
		assert !err.msg().contains('private reason')
	}
	if _ := save_vroom_sign_in(host, dest, fn (_ []u8) !VroomPreparedCredential {
		assert false
		return error('already consumed')
	}) {
		assert false
	}
}
