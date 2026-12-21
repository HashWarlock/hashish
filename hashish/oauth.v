module hashish

import hashish.internal.contracts
import json2
import net.urllib
import os
import time

// Only this provider-scoped identifier is returned to the harness. Profile
// claims, device codes and credentials do not belong in logs or tool results.
struct Identity {
	issuer  string
	subject string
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
	if !url.starts_with('https://') || url.len > 2048 || url.contains_any('#\\')
		|| url.bytes().any(it < 33 || it > 126) {
		return error('OAuth requires an HTTPS URL')
	}
	host := url[8..].all_before('/').all_before('?')
	if host.len == 0 || !host.bytes().all(it.is_alnum() || it in [`-`, `.`, `:`]) {
		return error('Invalid OAuth authority')
	}
	parsed := urllib.parse(url) or { return error('Invalid OAuth URL') }
	if parsed.host != host { return error('Invalid OAuth authority') }
	return 'https://' + host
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
	if oauth_origin(url)! !in c.origins {
		return error('OAuth origin is outside the approved issuer configuration')
	}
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
	if profile.code != 200 || sub.len == 0 || sub.len > 255 || sub.bytes().any(it < 33 || it > 126)
		|| ('iss' in profile.data && str_field(profile.data, 'iss') != c.issuer) {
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
	for start.elapsed() + interval * time.second < ttl * time.second {
		c.wait(interval * time.second)
		if start.elapsed() >= ttl * time.second { break }
		issued := time.now().unix()
		token := c.request(OAuthRequest{ url: endpoints.token, form: form })!
		if token.code == 400 {
			match str_field(token.data, 'error') {
				'authorization_pending' { continue }
				'slow_down' {
					interval += 5
					continue
				}
				'access_denied' { return error('Device authorization was denied') }
				'expired_token' { break }
				else { return error('Device authorization failed') }
			}
		}
		if token.code != 200 || str_field(token.data, 'token_type').to_lower() != 'bearer' {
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

fn oauth_login() !Identity {
	c := oauth_client()!
	session := c.sign_in()!
	save_oauth_cache(json2.encode(session))!
	return Identity{session.issuer, session.subject}
}

fn oauth_identity() !Identity {
	c := oauth_client()!
	raw := read_oauth_cache() or { return error(oauth_sign_in) }
	session := json2.decode[OAuthSession](raw, strict: true) or { return error(oauth_sign_in) }
	return c.verify(session)!
}

fn oauth_logout() ! {
	clear_oauth_cache()!
}
