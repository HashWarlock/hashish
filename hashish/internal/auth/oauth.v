module auth

import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.model { digest, field, str_field, strings_any }
import hashish.internal.schema { catalog_blank, schema_type }
import json2
import net.urllib
import os
import time

// Only this provider-scoped identifier is returned to the harness. Profile
// claims, device codes and credentials do not belong in logs or tool results.
pub struct Identity {
pub:
	issuer  string
	subject string
}

// Keep provider claims out of telemetry and key grants by issuer and subject.
pub fn (id Identity) principal() !string {
	if catalog_blank(id.issuer) || catalog_blank(id.subject) {
		return error('Missing verified user identity')
	}
	return digest(strings_any([id.issuer, id.subject]))
}

struct OAuthClient {
	issuer    string
	client_id string
	origins   []string
	request   fn (OAuthRequest) !OAuthResponse = oauth_https
	wait      fn (time.Duration)               = time.sleep
}

struct OAuthEndpoints {
	device   string
	token    string
	userinfo string
}

struct OAuthSession {
	issuer    string
	client_id string
	subject   string
	expires   i64
	token     string
}

const oauth_invalid = 'Invalid OAuth provider response'
const oauth_sign_in = 'Session unavailable or expired. Sign in with hashish login.'

// Keep the origin comparison literal to avoid parser differences between V,
// the user's browser and curl. The trusted launcher owns the allowlist.
fn oauth_origin(url string) !string {
	return oauth_checked_origin(url, none)!
}

fn oauth_checked_origin(url string, approved ?[]string) !string {
	if !contracts.oauth_url_safe(url.starts_with('https://'), url.len,
		url.bytes().all(it >= 33 && it <= 126), url.contains_any('#\\')) {
		return error('OAuth requires an HTTPS URL')
	}
	host := url[8..].all_before('/').all_before('?')
	parsed := urllib.parse(url) or { return error('Invalid OAuth URL') }
	origin := 'https://' + host
	listed := if origins := approved { origin in origins } else { false }
	valid, allowed := contracts.oauth_authority(host.len, host.bytes().all(it.is_alnum() || it in [
		`-`, `.`, `:`]), parsed.host == host, approved != none, listed)
	if !valid { return error('Invalid OAuth authority') }
	if !allowed { return error('OAuth origin is outside the approved issuer configuration') }
	return origin
}

fn new_oauth_client(issuer string, client_id string, extra string) !OAuthClient {
	if issuer == '' || client_id == '' {
		return error('Configure HASHSTACK_ISSUER and HASHSTACK_CLIENT_ID in the trusted launcher')
	}
	if issuer.contains('?') || client_id.len > 512 || client_id.bytes().any(it < 33 || it > 126) {
		return error('Invalid OAuth issuer or client ID')
	}
	mut origins := [oauth_origin(issuer)!]
	if extra != '' {
		for entry in extra.split(',') {
			if oauth_origin(entry)! != entry { return error('Expected an exact HTTPS origin') }
			origins << entry
		}
	}
	return OAuthClient{ issuer: issuer, client_id: client_id, origins: origins }
}

fn oauth_client() !OAuthClient {
	return new_oauth_client(os.getenv('HASHSTACK_ISSUER'), os.getenv('HASHSTACK_CLIENT_ID'),
		os.getenv('HASHSTACK_OAUTH_ORIGINS'))!
}

fn (c OAuthClient) endpoint(url string) !string {
	oauth_checked_origin(url, c.origins)!
	return url
}

fn (c OAuthClient) discover() !OAuthEndpoints {
	url := c.issuer.trim_right('/') + '/.well-known/openid-configuration'
	response := c.request(OAuthRequest{ url: url })!
	if response.code != 200 || str_field(response.data, 'issuer') != c.issuer {
		return error('OAuth issuer discovery failed or issuer mismatch')
	}
	return OAuthEndpoints{
		device:   c.endpoint(str_field(response.data, 'device_authorization_endpoint'))!
		token:    c.endpoint(str_field(response.data, 'token_endpoint'))!
		userinfo: c.endpoint(str_field(response.data, 'userinfo_endpoint'))!
	}
}

fn oauth_bearer(token string) bool {
	return token.len > 0 && token.len <= 8192 && token.bytes().all(it.is_alnum() || it in [
		`-`,
		`.`,
		`_`,
		`~`,
		`+`,
		`/`,
		`=`,
	])
}

// Ask the provider's authenticated UserInfo endpoint. Never decode or trust
// client-supplied JWT claims. A provider rejecting a token invalidates the call.
fn (c OAuthClient) userinfo(url string, token string) !string {
	if !oauth_bearer(token) { return error(oauth_invalid) }
	profile := c.request(OAuthRequest{ url: url, bearer: token })!
	sub := str_field(profile.data, 'sub')
	if !contracts.oauth_profile(profile.code, sub.len, sub.bytes().all(it >= 33 && it <= 126),
		'iss' in profile.data, str_field(profile.data, 'iss') == c.issuer) {
		return error(oauth_sign_in)
	}
	return sub
}

fn oauth_seconds(value json2.Any) !int {
	if !schema_type(value, 'integer') || value.f64() < 1 || value.f64() > 2147483647 {
		return error(oauth_invalid)
	}
	return value.int()
}

// RFC 8628. Only the short user code and the verification page are intended
// for display. A denied, expired or malformed grant never becomes a session.
fn (c OAuthClient) sign_in() !OAuthSession {
	endpoints := c.discover()!
	client := 'client_id=' + urllib.query_escape(c.client_id)
	start := time.new_stopwatch()
	device := c.request(OAuthRequest{ url: endpoints.device, form: client + '&scope=openid' })!
	if device.code != 200 { return error('Device authorization failed') }
	code := str_field(device.data, 'device_code')
	user := str_field(device.data, 'user_code')
	verification := c.endpoint(str_field(device.data, 'verification_uri'))!
	if code.len == 0 || code.len > 1024 || code.contains('\x00') || user.len == 0 || user.len > 64
		|| user.bytes().any(it < 33 || it > 126) {
		return error(oauth_invalid)
	}
	ttl := int_min(oauth_seconds(field(device.data, 'expires_in'))!, 1800)
	mut interval := oauth_seconds(device.data['interval'] or { json2.Any(5) })!
	eprintln('Open ${verification} and enter ${user} to sign in.')
	form := client + '&grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code&device_code=' +
		urllib.query_escape(code)
	for contracts.oauth_poll_in_time(start.elapsed() / time.second, interval, ttl) {
		c.wait(interval * time.second)
		if !contracts.oauth_poll_in_time(start.elapsed() / time.second, 0, ttl) { break }
		issued := time.now().unix()
		token := c.request(OAuthRequest{ url: endpoints.token, form: form })!
		action, delay := contracts.oauth_token_step(token.code, 'error' in token.data,
			str_field(token.data, 'error'), str_field(token.data, 'token_type').to_lower(), interval)
		if action == contracts.oauth_retry {
			interval = delay
			continue
		}
		if action == contracts.oauth_denied { return error('Device authorization was denied') }
		if action == contracts.oauth_expired { break }
		if action != contracts.oauth_granted {
			if token.code == 400 { return error('Device authorization failed') }
			return error('Device token request failed')
		}
		access := str_field(token.data, 'access_token')
		expires := contracts.oauth_expiry(issued, oauth_seconds(field(token.data, 'expires_in'))!)
		if expires == 0 { return error(oauth_sign_in) }
		sub := c.userinfo(endpoints.userinfo, access)!
		if expires <= time.now().unix() { return error(oauth_sign_in) }
		return OAuthSession{c.issuer, c.client_id, sub, expires, access}
	}
	return error('Device code expired. Run hashish login again.')
}

fn (c OAuthClient) verify(session OAuthSession) !Identity {
	if session.issuer != c.issuer || session.client_id != c.client_id
		|| session.expires <= time.now().unix() || !oauth_bearer(session.token) {
		return error(oauth_sign_in)
	}
	endpoints := c.discover()!
	sub := c.userinfo(endpoints.userinfo, session.token)!
	if session.expires <= time.now().unix() || sub != session.subject {
		return error(oauth_sign_in)
	}
	return Identity{c.issuer, sub}
}

// Only production entry points construct the native store. Unit tests
// supply an in-memory vault to avoid changing a developer's credentials.
interface SessionVault {
	get() !string
mut:
	put(data string) !
	erase() !
}

// Only upgrades need a cross-process guard. All new writes go straight
// to the native store. A freshly installed user never needs a writable home.
fn migration_guard(home string) !keystore.MigrationGuard {
	path := legacy_path(home)!
	if path == '' { return keystore.MigrationGuard{} }
	return keystore.lock_migration(os.dir(path))!
}

fn save_session(home string, data string, mut vault SessionVault) ! {
	guard := migration_guard(home)!
	defer { guard.release() }
	commit_session(home, data, mut vault)!
}

fn commit_session(home string, data string, mut vault SessionVault) ! {
	legacy_path(home)!
	vault.put(data)!
	if vault.get()! != data { return error('Could not verify the OS credential store') }
	retire_legacy(home)!
}

fn (c OAuthClient) login_with(home string, mut vault SessionVault) !Identity {
	session := c.sign_in()!
	save_session(home, json2.encode(session), mut vault)!
	return Identity{session.issuer, session.subject}
}

fn (c OAuthClient) identity_with(home string, mut vault SessionVault) !Identity {
	saved := vault.get()!
	raw := if saved == '' { legacy_session(home)! } else { saved }
	if !contracts.session_size_allowed(u64(raw.len), false) { return error(oauth_sign_in) }
	session := json2.decode[OAuthSession](raw, strict: true) or { return error(oauth_sign_in) }
	identity := c.verify(session)!
	// Never import an expired or mismatched legacy session. Reject access
	// until the live credential is in the keystore and the old copy is gone.
	finish_verification(home, saved, raw, mut vault)!
	return identity
}

// Network verification can take several seconds. Never hold the lock while
// contacting the issuer. A logout, login or replacement during that interval
// invalidates the pending import. A concurrent import of the same value is OK.
fn finish_verification(home string, saved string, raw string, mut vault SessionVault) ! {
	guard := migration_guard(home)!
	defer { guard.release() }
	current := vault.get()!
	if current == raw && current != '' {
		retire_legacy(home)!
		return
	}
	if saved != '' || current != '' || raw == '' || legacy_session(home)! != raw {
		return error(oauth_sign_in)
	}
	commit_session(home, raw, mut vault)!
}

fn logout_with(home string, mut vault SessionVault) ! {
	// Prevent a later login from resurrecting a pre-upgrade session.
	guard := migration_guard(home) or {
		vault.erase()!
		return err
	}
	defer { guard.release() }
	retire_legacy(home) or {
		vault.erase()!
		return err
	}
	vault.erase()!
	if vault.get()! != '' { return error('OS credential store did not delete the session') }
}

pub fn oauth_login() !Identity {
	mut vault := keystore.SessionStore{}
	return oauth_client()!.login_with(os.user_home_dir()!, mut vault)!
}

pub fn oauth_identity() !Identity {
	mut vault := keystore.SessionStore{}
	return oauth_client()!.identity_with(os.user_home_dir()!, mut vault)!
}

pub fn oauth_logout() ! {
	mut vault := keystore.SessionStore{}
	logout_with(os.user_home_dir()!, mut vault)!
}
