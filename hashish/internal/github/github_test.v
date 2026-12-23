module github

import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2
import os
import rand

fn test_github_credentials_do_not_fall_back_on_invalid_tokens() {
	for signed_in in [false, true] {
		for public_access in [false, true] {
			assert contracts.github_route(4000, true, signed_in, public_access) == contracts.github_bearer
			assert contracts.github_route(4001, true, signed_in, public_access) == contracts.github_deny
			assert contracts.github_route(1, false, signed_in, public_access) == contracts.github_deny
		}
	}
	assert contracts.github_route(0, true, false, false) == contracts.github_deny
	assert contracts.github_route(0, true, false, true) == contracts.github_public
	assert contracts.github_route(0, true, true, true) == contracts.github_keychain
}

fn test_github_validates_before_transport() {
	for repo in ['', 'org', '/r', '-org/r', 'org-/r', 'https://github.com/a/b', 'a/b/c', 'a/..',
		'a/.', 'a/b?token=1', 'a/%2f', 'o/r\nfoo', 'org/a;b'] {
		assert !github_repository_name(repo)
	}
	for repo in ['a/b', 'org/.github', 'Example-Co/UI.tools', 'a-b/a_b-2'] {
		assert github_repository_name(repo)
	}
	if _ := github_repos(0) {
		assert false
	} else {
		assert err.msg() == 'Expected a positive page number.'
	}
	if _ := github_seed('a/..') {
		assert false
	} else {
		assert err.msg() == 'Expected a GitHub repository in owner/name format.'
	}
}

// Exercise the environment boundary even on platforms without /bin/sh.
fn test_github_transport_environment() {
	lookup := fn (key string) ?string { return 'fixture-' + key }
	curl := github_environment('curl', lookup)
	gh := github_environment('gh', lookup)
	for env in [curl, gh] {
		for key in ['SystemRoot', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY', 'SSL_CERT_FILE', 'SSL_CERT_DIR'] {
			assert env[key] == 'fixture-' + key
		}
		$if !windows {
			assert env['https_proxy'] == 'fixture-https_proxy'
		}
		for key in ['HASHSTACK_MONGODB_URI', 'HASHSTACK_NEO4J_PASSWORD', 'GITHUB_TOKEN',
			'GH_TOKEN', 'GH_ENTERPRISE_TOKEN', 'GH_DEBUG', 'SSLKEYLOGFILE', 'LD_PRELOAD'] {
			assert key !in env
		}
	}
	assert curl['CURL_CA_BUNDLE'] == 'fixture-CURL_CA_BUNDLE'
	assert 'CURL_CA_BUNDLE' !in gh
	assert gh['GH_PROMPT_DISABLED'] == '1'
	for key in ['GH_CONFIG_DIR', 'DBUS_SESSION_BUS_ADDRESS', 'HOME', 'XDG_RUNTIME_DIR',
		'XDG_CONFIG_HOME', 'USERPROFILE', 'APPDATA'] {
		assert gh[key] == 'fixture-' + key
		assert key !in curl
	}
}

// Restrict PATH to temporary stand-ins so no test can contact a real account.
fn test_github_curl_and_keychain() ! {
	$if windows {
		return
	}
	path := os.join_path(os.temp_dir(), 'hashstack-gh-' + rand.uuid_v4())
	os.mkdir(path, mode: 0o700)!
	env := os.environ()
	defer {
		for key in ['PATH', 'GITHUB_TOKEN', 'GH_TOKEN', 'HASHISH_GITHUB_CREDENTIAL', 'GH_CONFIG_DIR',
			'HASHSTACK_NEO4J_PASSWORD', 'SSLKEYLOGFILE', 'HTTPS_PROXY'] {
			if key in env {
				os.setenv(key, env[key], true)
			} else {
				os.unsetenv(key)
			}
		}
		os.rmdir_all(path) or {}
	}
	os.setenv('PATH', path, true)
	os.setenv('GH_CONFIG_DIR', path, true)
	os.setenv('HASHSTACK_NEO4J_PASSWORD', 'fixture-other', true)
	os.setenv('SSLKEYLOGFILE', os.join_path(path, 'tls.log'), true)
	os.setenv('HTTPS_PROXY', 'https://proxy.invalid', true)
	os.setenv('GITHUB_TOKEN', 'fixture-primary', true)
	os.setenv('GH_TOKEN', 'fixture-fallback', true)
	// Never reach the operator's real credential manager from the fixture.
	os.setenv('HASHISH_GITHUB_CREDENTIAL', 'unsupported', true)
	if _ := github_token() { assert false }
	os.unsetenv('HASHISH_GITHUB_CREDENTIAL')
	curl := os.join_path(path, 'curl')
	os.write_file(curl, r'#!/bin/sh
set -eu
[ "$1" = "--disable" ]
[ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]
[ -z "${HASHSTACK_NEO4J_PASSWORD:-}${SSLKEYLOGFILE:-}${GH_CONFIG_DIR:-}" ]
[ "$HTTPS_PROXY" = "https://proxy.invalid" ]
case "$*" in *fixture*|*--location*) exit 1;; esac
IFS= read -r header || header=""
case "$*" in
  *https://api.github.com/repos/example-co/ui.tools*)
    [ "$header" = "Authorization: Bearer fixture-primary" ]
    echo "{\"name\":\"UI.tools\",\"html_url\":\"https://github.com/Example-Co/UI.tools\",\"archived\":true,\"extra\":\"secret\"}" ;;
  *https://api.github.com/repos/org/.github*)
    [ -z "$header" ]
    echo "{\"name\":\".github\",\"description\":null,\"language\":null}" ;;
  *https://api.github.com/user/repos\?affiliation=owner\&sort=pushed\&per_page=30\&page=2*)
    [ "$header" = "Authorization: Bearer fixture-fallback" ]
    echo "[{\"full_name\":\"octocat/app\",\"visibility\":\"private\",\"extra\":\"secret\"}]" ;;
  *https://api.github.com/repos/org/denied*) echo "secret"; printf 404; exit 0 ;;
  *https://api.github.com/repos/org/unframed*) printf 200; exit 0 ;;
  *https://api.github.com/repos/org/redirect*) echo "{\"name\":\"secret\"}"; printf 302; exit 0 ;;
  *https://api.github.com/repos/org/malformed*) echo "secret" ;;
  *https://api.github.com/user*) echo "{\"login\":\"octocat\",\"id\":999,\"email\":\"secret\"}" ;;
  *) echo "secret" >&2; exit 1 ;;
esac
printf 200
')!
	os.chmod(curl, 0o700)!
	seed := github_seed('example-co/ui.tools')!
	assert !encode(seed).contains('secret')
	component := field(seed, 'components').as_array()[0].as_map()
	assert str_field(component, 'repoUrl') == 'https://github.com/Example-Co/UI.tools'
	assert field(component, 'archived').bool()
	assert field(seed, 'meta').as_map().len == 1
	account := github_status()!.as_map()
	assert account.len == 2 && field(account, 'id').int() == 999
	assert str_field(account, 'login') == 'octocat'
	os.unsetenv('GITHUB_TOKEN')
	repos := github_repos(2)!.as_map()
	assert !encode(repos).contains('secret')
	assert field(repos, 'page').int() == 2
	repo := field(repos, 'repositories').as_array()[0].as_map()
	assert str_field(repo, 'name') == 'octocat/app'
	assert !field(repo, 'archived').bool()
	if _ := github_seed('org/denied') {
		assert false
	} else {
		assert err.msg() == 'GitHub request failed (HTTP 404). Check your account and repository access.'
	}
	if _ := github_seed('org/malformed') {
		assert false
	} else {
		assert err.msg() == 'GitHub returned invalid JSON.'
	}
	if _ := github_seed('org/unframed') {
		assert false
	} else {
		assert err.msg() == github_unreachable
	}
	if _ := github_seed('org/redirect') {
		assert false
	} else {
		assert err.msg() == 'GitHub request failed (HTTP 302). Check your account and repository access.'
	}
	if _ := github_seed('org/transport') {
		assert false
	} else {
		assert err.msg() == github_unreachable
	}
	os.unsetenv('GH_TOKEN')
	if _ := github_status() {
		assert false
	} else {
		assert err.msg() == 'Sign in with gh auth login --hostname github.com or configure GH_TOKEN.'
	}
	public_seed := github_seed('org/.github')!
	empty := field(public_seed, 'components').as_array()[0].as_map()
	assert str_field(empty, 'repoUrl') == 'https://github.com/org/.github'
	assert field(empty, 'lastPush') is json2.Null
	assert field(empty, 'language').str() == ''
	assert field(empty, 'description').str() == ''
	gh := os.join_path(path, 'gh')
	os.write_file(gh, r'#!/bin/sh
set -eu
[ "$GH_PROMPT_DISABLED" = 1 ]
[ -z "${HASHSTACK_NEO4J_PASSWORD:-}${SSLKEYLOGFILE:-}" ]
[ "$HTTPS_PROXY" = "https://proxy.invalid" ]
[ "$GH_CONFIG_DIR" = "$PATH" ]
case "$*" in
  "auth status --hostname github.com") exit 0 ;;
  "api --hostname github.com --method GET /user") echo "{\"login\":\"keychain\",\"id\":123}" ;;
  *) echo "sensitive diagnostic" >&2; exit 1 ;;
esac
')!
	os.chmod(gh, 0o700)!
	assert str_field(github_status()!.as_map(), 'login') == 'keychain'
	os.setenv('GH_TOKEN', 'bad\nheader', true)
	if _ := github_status() {
		assert false
	} else {
		assert err.msg() == 'Invalid GitHub token.'
	}
	os.unsetenv('GH_TOKEN')
	if _ := github_repos(1) {
		assert false
	} else {
		assert err.msg() == github_unreachable
	}
}
