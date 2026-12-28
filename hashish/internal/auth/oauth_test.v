module auth

import json2
import os
import rand
import time

fn test_principal_preserves_existing_audit_and_grant_keys() ! {
	id := Identity{'https://id.example', 'user-42'}
	key := id.principal()!
	assert key == 'sha256:f5d5a26c4850d2486d3085957b6f31173cbc09db6b8afdc19129874b46733d5d'
	other := Identity{'https://another.example', id.subject}
	assert other.principal()! != key
	for invalid in [Identity{'', id.subject}, Identity{id.issuer, '  '}] {
		if _ := invalid.principal() {
			assert false
		}
	}
}

fn test_oauth_urls_and_endpoint_boundaries() ! {
	for bad in ['http://auth.example', 'https://auth.example#frag', 'https://user@auth.example',
		'https://auth.example\\@other.example', 'https://auth.example?issuer=x',
		'https://auth.example/\nextra'] {
		if _ := new_oauth_client(bad, 'client', '') {
			assert false, bad
		}
	}
	c := new_oauth_client('https://auth.example/tenant', 'client', 'https://profile.example')!
	assert c.endpoint('https://profile.example/userinfo')! == 'https://profile.example/userinfo'
	for bad in ['https://auth.example.other.example/token', 'https://auth.example@other.example/',
		'https://auth.example:443/token', 'http://auth.example/token'] {
		if _ := c.endpoint(bad) {
			assert false, bad
		}
	}
	if _ := new_oauth_client('https://auth.example', 'client', 'https://profile.example/subpath') {
		assert false
	}
	for invalid in ['bad header', 'abc\r\nX: request', '', '!'] {
		assert !oauth_bearer(invalid)
	}
	assert oauth_bearer('opaque-token_1+/=')
}

fn example_discovery() OAuthResponse {
	return OAuthResponse{200, {
		'issuer':                        json2.Any('https://id.example')
		'device_authorization_endpoint': 'https://id.example/device'
		'token_endpoint':                'https://id.example/token'
		'userinfo_endpoint':             'https://id.example/profile'
	}}
}

struct OAuthTrace {
mut:
	calls    int
	attempts int
	delays   []int
}

fn test_oauth_polling_verification_and_revocation() ! {
	base := new_oauth_client('https://id.example', 'client+1', '')!
	mut track := &OAuthTrace{}
	c := OAuthClient{
		...base
		request: fn [mut track] (req OAuthRequest) !OAuthResponse {
			track.calls++
			match req.url {
				'https://id.example/.well-known/openid-configuration' { return example_discovery() }
				'https://id.example/device' {
					assert req.form == 'client_id=client%2B1&scope=openid'
					return OAuthResponse{200, {
						'device_code':      json2.Any('D+Code')
						'user_code':        'ABCD'
						'verification_uri': 'https://id.example/link'
						'expires_in':       90
					}}
				}
				'https://id.example/token' {
					assert req.form.ends_with('&device_code=D%2BCode')
					track.attempts++
					if track.attempts == 1 {
						return OAuthResponse{400, {
							'error': json2.Any('authorization_pending')
						}}
					}
					if track.attempts == 2 {
						return OAuthResponse{400, {
							'error': json2.Any('slow_down')
						}}
					}
					return OAuthResponse{200, {
						'token_type':   json2.Any('bearer')
						'access_token': 'opaque-secret'
						'expires_in':   3600
						'id_token':     'untrusted'
					}}
				}
				'https://id.example/profile' {
					assert req.bearer == 'opaque-secret'
					if track.calls > 8 {
						return OAuthResponse{401, {
							'error': json2.Any('opaque-secret')
						}}
					}
					return OAuthResponse{200, {
						'sub':   json2.Any('user-42')
						'email': 'not-recorded'
					}}
				}
				else { return error('Unexpected endpoint') }
			}
		}
		wait:    fn [mut track] (duration time.Duration) {
			track.delays << int(duration / time.second)
		}
	}
	session := c.sign_in()!
	assert track.delays == [5, 5, 10]
	assert session.subject == 'user-42'
	assert session.token == 'opaque-secret'
	assert c.verify(session)! == Identity{'https://id.example', 'user-42'}
	assert track.calls == 8
	if _ := c.verify(session) {
		assert false
	} else {
		assert err.msg() == oauth_sign_in
	}
}

fn test_oauth_rejects_wrong_session_identity_and_provider() ! {
	base := new_oauth_client('https://id.example', 'client', '')!
	session := OAuthSession{base.issuer, base.client_id, 'expected', time.now().unix() + 60, 'opaque'}
	mut track := &OAuthTrace{}
	c := OAuthClient{
		...base
		request: fn [mut track] (req OAuthRequest) !OAuthResponse {
			track.calls++
			if req.url.ends_with('/openid-configuration') { return example_discovery() }
			return OAuthResponse{200, {
				'sub': json2.Any('different')
			}}
		}
	}
	for bad in [OAuthSession{ ...session, issuer: 'https://other.example' },
		OAuthSession{ ...session, client_id: 'other' }, OAuthSession{ ...session, expires: 1 },
		OAuthSession{ ...session, token: 'token\nX: leaked' }] {
		if _ := c.verify(bad) {
			assert false
		}
	}
	assert track.calls == 0
	if _ := c.verify(session) {
		assert false
	}
	assert track.calls == 2
	wrong := OAuthClient{
		...base
		request: fn (req OAuthRequest) !OAuthResponse {
			assert req.bearer == ''
			return OAuthResponse{200, {
				'issuer': json2.Any('https://other.example')
			}}
		}
	}
	if _ := wrong.verify(session) {
		assert false
	}
}

// This test file is compiled independently. Exercise the transport against
// a synthetic session store, never the platform account or user keychain.
struct TestVault {
mut:
	value string
}

fn (vault TestVault) get() !string {
	return vault.value
}

fn (mut vault TestVault) put(data string) ! {
	vault.value = data
}

fn (mut vault TestVault) erase() ! {
	vault.value = ''
}

fn test_oauth_cli_transport_and_login_lifecycle() ! {
	$if windows {
		return
	}
	dir := os.join_path(os.temp_dir(), 'hashstack-oauth-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	old := os.environ()
	settings := {
		'HOME':                    dir
		'PATH':                    dir
		'HASHSTACK_ISSUER':        'https://id.example'
		'HASHSTACK_CLIENT_ID':     'demo'
		'HASHSTACK_OAUTH_ORIGINS': ''
		'GH_TOKEN':                'should-not-leak'
	}
	defer {
		for key, _ in settings {
			if key in old { os.setenv(key, old[key], true) } else { os.unsetenv(key) }
		}
		os.rmdir_all(dir) or {}
	}
	for key, value in settings { os.setenv(key, value, true) }
	exe := os.join_path(dir, 'curl')
	os.write_file(exe, r'#!/bin/sh
set -eu
[ "$1" = "--disable" ]
[ -z "${GH_TOKEN:-}" ]
case "$*" in *secret*|*--location*) exit 1;; esac
input=""
IFS= read -r input || true
case "$*" in
  */openid-configuration*)
    echo "{\"issuer\":\"https://id.example\",\"device_authorization_endpoint\":\"https://id.example/device\",\"token_endpoint\":\"https://id.example/token\",\"userinfo_endpoint\":\"https://id.example/profile\"}" ;;
  */device*)
    [ "$input" = "client_id=demo&scope=openid" ]
    echo "{\"verification_uri\":\"https://id.example/login\",\"device_code\":\"secret-one\",\"user_code\":\"ABCD\",\"expires_in\":60,\"interval\":1}" ;;
  */token*)
    case "$input" in *device_code=secret-one) ;; *) exit 1;; esac
    echo "{\"token_type\":\"Bearer\",\"access_token\":\"secret-two\",\"expires_in\":600}" ;;
  */profile*)
    [ "$input" = "Authorization: Bearer secret-two" ]
    echo "{\"sub\":\"user-42\"}" ;;
  */redirect*) echo "secret"; printf 302; exit 0 ;;
  *) echo "secret"; printf 200; exit 0 ;;
esac
printf 200
')!
	os.chmod(exe, 0o700)!
	mut store := TestVault{}
	client := oauth_client()!
	if _ := client.identity_with(dir, mut store) {
		assert false
	}
	expected := Identity{'https://id.example', 'user-42'}
	assert client.login_with(dir, mut store)! == expected
	saved := json2.decode[OAuthSession](store.value, strict: true)!
	assert saved.subject == expected.subject && saved.token == 'secret-two'
	assert !os.exists(os.join_path(dir, '.hashstack-auth'))
	assert client.identity_with(dir, mut store)! == expected
	logout_with(dir, mut store)!
	assert store.value == ''
	assert !os.exists(os.join_path(dir, '.hashstack-auth'))
	if _ := client.identity_with(dir, mut store) {
		assert false
	}
	for path in ['redirect', 'invalid'] {
		if _ := oauth_https(OAuthRequest{ url: 'https://id.example/' + path }) {
			assert false
		} else {
			assert !err.msg().contains('secret')
		}
	}
}

fn test_directory_requires_verified_owner_and_fixed_same_issuer_paths() ! {
	base := new_oauth_client('https://id.example', 'client', 'https://external.example')!
	owner := Identity{base.issuer,'owner'}.principal()!
	session := OAuthSession{base.issuer,base.client_id,'owner',time.now().unix()+3600,'synthetic'}
	mut vault := &TestVault{value: json2.encode(session)}
	mut trace := &OAuthTrace{}
	client := OAuthClient{
		...base
		request: fn [mut vault, mut trace] (req OAuthRequest) !OAuthResponse {
			match req.url {
				'https://id.example/.well-known/openid-configuration' { return example_discovery() }
				'https://id.example/profile' {
					assert req.bearer == 'synthetic'
					return OAuthResponse{200,{'sub':json2.Any('owner')}}
				}
				'https://id.example/v1/organizations/org/members' {
					trace.calls++
					assert req.bearer == 'synthetic'
					return OAuthResponse{200,{'ok':json2.Any(true)}}
				}
				'https://id.example/v1/organizations/org/groups' {
					trace.calls++
					vault.value = ''
					return OAuthResponse{200,{'ok':json2.Any(true)}}
				}
				else { assert false, req.url }
			}
			return error('Unexpected path')
		}
	}
	for org in ['../else','//other','a?b','%2e%2e','org/name','','a'.repeat(129)] {
		if _ := client.directory_list(vault, owner, org, 'members') { assert false }
	}
	if _ := client.directory_list(vault, 'wrong', 'org', 'members') { assert false }
	if _ := client.directory_list(vault, owner, 'org', 'access') { assert false }
	assert trace.calls == 0
	assert client.directory_list(vault, owner, 'org', 'members')!['ok']!.bool()
	if _ := client.directory_list(vault, owner, 'org', 'groups') { assert false }
	assert trace.calls == 2
}
