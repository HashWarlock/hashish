module auth

// Radius browser login using an admitted Vroom loopback page. Adapted
// from Pi packages/ai/src/auth/oauth/radius.ts. See docs/vroom/PI-LICENSE.
import crypto.rand as secure
import crypto.sha256
import crypto.subtle
import encoding.base64
import hashish.internal.contracts
import hashish.internal.model
import json2
import net.urllib
import time

pub const radius_flow = 'pi.providers.radius'

struct RadiusService {
	gateway   string
	authority string
	request   fn (OAuthRequest) !OAuthResponse = oauth_https
}

// Only the authenticated person's own page may receive url. Exchange
// happens in the host. No grant or verifier is returned to the page.
@[noinit]
pub struct RadiusSignIn {
	host     SignIns
	service  RadiusService
	redirect OAuthRedirect
pub:
	attempt string
	url     string
}

pub fn (_ RadiusSignIn) str() string { return '[private Radius sign-in]' }

// Trusted host configuration only. The item and gateway are both
// authorization inputs and both participate in the keyring scope.
pub fn (host SignIns) radius(returns OAuthReturns, page string, thing string, gateway string, authority string) !RadiusSignIn {
	for origin in [gateway, authority] {
		_, tls := caught_origin(origin)
		if !tls || !sign_in_name(origin) { return error(credential_failed) }
	}
	return host.begin_radius(returns, page, thing, RadiusService{ gateway: gateway, authority: authority })!
}

fn (host SignIns) begin_radius(returns OAuthReturns, page string, thing string, service RadiusService) !RadiusSignIn {
	local, _ := caught_origin(page)
	if !local { return error(credential_failed) }
	id := host.start(radius_flow, 'oauth', thing, service.gateway)!
	return host.prepare_radius(returns, page, id, service) or {
		host.cancel(id)
		return err
	}
}

fn (host SignIns) prepare_radius(returns OAuthReturns, page string, id string, service RadiusService) !RadiusSignIn {
	state := secure.bytes(32)!.hex()
	mut verifier := secure.bytes(32)!.hex().bytes()
	defer { subtle.secure_zero(mut verifier) }
	challenge := base64.url_encode(sha256.sum(verifier)).trim_right('=')
	config := service.request(OAuthRequest{ url: service.gateway + '/v1/oauth' }) or { return error(credential_failed) }
	endpoint := model.str_field(config.data, 'authorizationEndpoint')
	discovered, _ := return_target(endpoint) or { return error(credential_failed) }
	if config.code != 200 || discovered != service.authority { return error(credential_failed) }
	choice := host.redirect(id, returns, page, 'loopback', '', state, chan int{})!
	redirect := choice.caught or { return error(credential_failed) }
	host.bind_verifier(id, verifier)!
	url := endpoint + '?response_type=code&client_id=pi-gateway&redirect_uri=' + urllib.query_escape(redirect.uri) +
		'&scope=gateway+offline_access&code_challenge=' + challenge + '&code_challenge_method=S256&handoff=url&state=' + state
	return RadiusSignIn{host, service, redirect, id, url}
}

fn (host SignIns) bind_verifier(id string, value []u8) ! {
	mut s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	mut entry := s.entries[id] or { return error(no_attempt) }
	if !s.valid(entry) || entry.done || entry.taken || entry.verifier.len != 0 {
		return error(no_attempt)
	}
	entry.verifier = value.clone()
}

fn (login RadiusSignIn) verifier(reply AuthorizationCode) ![]u8 {
	mut s := login.host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	mut entry := s.entries[login.attempt] or { return error(no_attempt) }
	pending := s.current == login.attempt && !entry.done && !entry.taken && entry.flow == radius_flow
		&& entry.target == login.service.gateway
	issuer := reply.iss == '' || reply.iss == login.service.gateway
	if !contracts.sign_in_exchange(s.valid(entry), pending, reply.code != '', issuer, entry.verifier.len) {
		return error(no_attempt)
	}
	value := entry.verifier.clone()
	subtle.secure_zero(mut entry.verifier)
	entry.verifier.clear()
	return value
}

// Wait once on a worker while the HTTP listener services callbacks.
// Cancel, expiry, replacement and permission changes invalidate the
// pending grant. A duplicate waiter cannot consume a successful login.
pub fn (login RadiusSignIn) complete() ! {
	reply, denied := login.redirect.attempt.take() or { return error(no_attempt) }
	login.exchange_code(reply, denied) or {
		login.host.cancel(login.attempt)
		return err
	}
}

fn (login RadiusSignIn) exchange_code(reply AuthorizationCode, denied bool) ! {
	if denied { return error(credential_failed) }
	mut verifier := login.verifier(reply)!
	defer { subtle.secure_zero(mut verifier) }
	form := 'grant_type=authorization_code&client_id=pi-gateway&redirect_uri=' + urllib.query_escape(login.redirect.uri) +
		'&code=' + urllib.query_escape(reply.code) + '&code_verifier=' + verifier.bytestr()
	result := login.service.request(OAuthRequest{ url: login.service.gateway + '/v1/oauth/token', form: form }) or {
		return error(credential_failed)
	}
	mut raw := radius_tokens(login.service.gateway, result)!
	defer { subtle.secure_zero(mut raw) }
	login.host.finish(login.attempt, raw)!
}

fn radius_tokens(gateway string, result OAuthResponse) ![]u8 {
	data := result.data
	access := model.str_field(data, 'access_token')
	refresh := model.str_field(data, 'refresh_token')
	bearer := 'token_type' !in data || model.str_field(data, 'token_type').to_lower_ascii() == 'bearer'
	seconds := oauth_seconds(model.field(data, 'expires_in')) or { return error(credential_failed) }
	if !contracts.sign_in_tokens(result.code, oauth_bearer(access), oauth_bearer(refresh), bearer, seconds) {
		return error(credential_failed)
	}
	mut value := {
		'type':    json2.Any('oauth')
		'gateway': json2.Any(gateway)
		'access':  json2.Any(access)
		'refresh': json2.Any(refresh)
		'expires': json2.Any(time.now().unix_milli() + i64(seconds - 60) * 1000)
	}
	if 'scope' in data {
		scope := model.str_field(data, 'scope')
		if scope.len > 4096 || scope == '' || scope.bytes().any(it < 32 || it >= 127) {
			return error(credential_failed)
		}
		value['scope'] = scope
	}
	return model.encode(value).bytes()
}

// Mount the built-in Radius browser flow on an authorized product
// page. The gateway is part of both the grant and the keyring identity.
pub fn (host SignIns) radius_page(returns OAuthReturns, page string, thing string, gateway string, authority string) !ProviderPage {
	for origin in [gateway, authority] {
		_, tls := caught_origin(origin)
		if !tls || !sign_in_name(origin) { return error(credential_failed) }
	}
	return host.radius_form(returns, page, thing, RadiusService{ gateway: gateway, authority: authority })!
}

fn (host SignIns) radius_form(returns OAuthReturns, page string, thing string, service RadiusService) !ProviderPage {
	local, _ := caught_origin(page)
	if !local || !sign_in_name(thing) { return error(credential_failed) }
	return host.provider_page(ProviderForm{
		page:    page
		name:    'Radius'
		flow:    radius_flow
		thing:   thing
		target:  service.gateway
		methods: [ProviderMethod{'oauth', 'Sign in with your browser', true}]
		origins: [service.authority]
	}, fn [returns, service] (action ProviderAction) !ProviderStep {
		login := action.host.prepare_radius(returns, action.page, action.attempt, service)!
		spawn login.wait_for_page()
		return ProviderStep{ url: login.url }
	})!
}

fn (login RadiusSignIn) wait_for_page() {
	reply, denied := login.redirect.attempt.take() or { return }
	login.exchange_code(reply, denied) or {
		mut s := login.host.state
		s.gate.lock()
		defer { s.gate.unlock() }
		mut entry := s.entries[login.attempt] or { return }
		if entry.done || entry.taken || !s.valid(entry) { return }
		subtle.secure_zero(mut entry.verifier)
		entry.verifier.clear()
		entry.page = ProviderProgress{
			failed:   true
			refusal:  if denied { 'Radius sign-in was declined.' } else { 'Radius sign-in failed.' }
			revision: entry.page.revision + 1
		}
	}
}
