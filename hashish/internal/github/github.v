module github

import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.model { field, parse_json, str_field }
import json2
import os
import strings
import time

const github_unreachable = 'Could not reach GitHub. Check the repository name and network connection.'
const github_timeout = 15 * time.second
const github_max_bytes = 2 * 1024 * 1024

fn github_repository_name(repo string) bool {
	parts := repo.split('/')
	if parts.len != 2 {
		return false
	}
	owner, name := parts[0], parts[1]
	return owner != '' && owner[0].is_alnum() && owner[owner.len - 1].is_alnum()
		&& owner.bytes().all(it.is_alnum() || it == `-`)
		&& name !in ['', '.', '..'] && name.bytes().all(it.is_alnum() || it in [`-`, `_`, `.`])
}

// Forward HTTPS and CA settings only. gh also needs its profile and access
// to desktop credential services. Keep unrelated secrets, tracing, and TLS
// key logging out of both children, even when using a stored GitHub token.
fn github_environment(tool string, lookup fn (string) ?string) map[string]string {
	mut env := {
		'LC_ALL': 'C'
	}
	mut keys := ['SystemRoot', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY', 'SSL_CERT_FILE', 'SSL_CERT_DIR']
	$if !windows {
		keys << ['https_proxy', 'all_proxy', 'no_proxy']
	}
	if tool == 'gh' {
		keys << ['HOME', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA', 'GH_CONFIG_DIR', 'XDG_CONFIG_HOME',
			'XDG_RUNTIME_DIR', 'DBUS_SESSION_BUS_ADDRESS', 'PATH', 'PATHEXT']
		env['GH_PROMPT_DISABLED'] = '1'
	} else {
		keys << 'CURL_CA_BUNDLE'
	}
	for key in keys {
		if value := lookup(key) { env[key] = value }
	}
	return env
}

// Run literal argv with a bounded response and no child diagnostics on the CLI.
// Only explicit GitHub operations call this adapter.
fn github_command(tool string, args []string, token string) !string {
	exe := os.find_abs_path_of_executable(tool) or {
		return error('Install ${tool} to use this GitHub operation.')
	}
	mut env := github_environment(tool, os.getenv_opt)
	mut argv := args.clone()
	if token != '' {
		$if windows {
			// curl 8.3+ can expand a variable without exposing its value in argv.
			env['GH_TOKEN'] = token
			argv << ['--variable', '%GH_TOKEN', '--expand-header', 'Authorization: Bearer {{GH_TOKEN}}']
		} $else {
			argv << ['--header', '@-']
		}
	}
	mut p := os.new_process(exe)
	p.set_args(argv)
	p.set_environment(env)
	p.set_redirect_stdio()
	p.run()
	defer { p.close() }
	if p.pid <= 0 {
		return error(github_unreachable)
	}
	$if !windows {
		if token != '' {
			p.stdin_write('Authorization: Bearer ${token}\n')
		}
		os.fd_close(p.stdio_fd[0])
		p.stdio_fd[0] = -1
	}
	timer := time.new_stopwatch()
	mut output := strings.new_builder(1024)
	for p.is_alive() {
		if !contracts.transfer_within_limits(timer.elapsed(), output.len, github_timeout, github_max_bytes) {
			p.signal_kill()
			p.wait()
			return error(github_unreachable)
		}
		block := p.stdout_read()
		p.stderr_read()
		if block.len == 0 {
			time.sleep(5 * time.millisecond)
		} else {
			output.write_string(block)
		}
	}
	p.wait()
	if p.code != 0 {
		return error(github_unreachable)
	}
	output.write_string(p.stdout_slurp())
	if !contracts.transfer_within_limits(timer.elapsed(), output.len, github_timeout, github_max_bytes) {
		return error(github_unreachable)
	}
	return output.str()
}

fn github_token() !string {
	if keystore.selected('github')! {
		credentials := keystore.integration('github')!
		return credentials['GH_TOKEN'] or { return error('Missing stored GitHub credential') }
	}
	primary := os.getenv('GITHUB_TOKEN')
	return if primary != '' { primary } else { os.getenv('GH_TOKEN') }
}

fn github_read(path string, anonymous bool) !json2.Any {
	token := github_token()!
	mut signed_in := false
	if token == '' {
		if _ := github_command('gh', ['auth', 'status', '--hostname', 'github.com'], '') {
			signed_in = true
		}
	}
	route := contracts.github_route(token.len, token.bytes().all(it > 32 && it < 127), signed_in,
		anonymous)
	match route {
		contracts.github_keychain {
			// gh manages its own keychain. Never request or print a stored token.
			body := github_command('gh', ['api', '--hostname', 'github.com', '--method', 'GET',
				'/${path}'], '')!
			return parse_json(body) or { return error('GitHub returned invalid JSON.') }
		}
		contracts.github_bearer, contracts.github_public {}
		else {
			if token != '' {
				return error('Invalid GitHub token.')
			}
			return error('Sign in with gh auth login --hostname github.com or configure GH_TOKEN.')
		}
	}
	// Disable curlrc and use the system trust store and HTTPS proxy. No redirects.
	reply := github_command('curl', ['--disable', '--silent', '--max-time', '15', '--proto', '=https',
		'--header', 'Accept: application/vnd.github+json', '--write-out', '\n%{http_code}',
		'https://api.github.com/${path}'], token)!
	code := contracts.http_status(reply.all_after_last('\n'))
	if !reply.contains('\n') || code == 0 {
		return error(github_unreachable)
	}
	if !contracts.http_success(code) {
		return error('GitHub request failed (HTTP ${code}). Check your account and repository access.')
	}
	return parse_json(reply.all_before_last('\n')) or { return error('GitHub returned invalid JSON.') }
}

// github_status identifies the authenticated account without exposing other profile fields.
pub fn github_status() !json2.Any {
	account := github_read('user', false)!.as_map()
	login := field(account, 'login')
	id := field(account, 'id')
	if login !is string || login == '' || (id !is int && id !is i64 && id !is u64 && id !is f64)
		|| id.f64() < 1 || id.f64() > 9007199254740991.0 || id.f64() != f64(id.i64()) {
		return error('GitHub returned an invalid account.')
	}
	return json2.Any({
		'login': json2.Any(login)
		'id':    id.i64()
	})
}

// github_repos lists owned repositories in descending order of last push.
pub fn github_repos(page int) !json2.Any {
	if page < 1 {
		return error('Expected a positive page number.')
	}
	data := github_read('user/repos?affiliation=owner&sort=pushed&per_page=30&page=${page}', false)!
	if data !is []json2.Any {
		return error('GitHub returned an invalid repository list.')
	}
	mut repos := []json2.Any{}
	for item in data {
		repo := item.as_map()
		name := field(repo, 'full_name')
		if name !is string || !github_repository_name(name) {
			return error('GitHub returned an invalid repository name.')
		}
		archived := field(repo, 'archived')
		repos << json2.Any({
			'name':       json2.Any(name)
			'visibility': str_field(repo, 'visibility')
			'archived':   archived is bool && archived
		})
	}
	return json2.Any({
		'page':         json2.Any(page)
		'repositories': repos
	})
}

// github_seed imports a whitelisted subset of one repository's metadata.
pub fn github_seed(repo string) !map[string]json2.Any {
	if !github_repository_name(repo) {
		return error('Expected a GitHub repository in owner/name format.')
	}
	info := github_read('repos/${repo}', true)!.as_map()
	name := field(info, 'name')
	if name !is string || name == '' {
		return error('GitHub response is missing the repository name.')
	}
	url := str_field(info, 'html_url')
	source := if url == '' { 'https://github.com/${repo}' } else { url }
	description := str_field(info, 'description')
	archived := field(info, 'archived')
	component := json2.Any({
		'name':        json2.Any(name)
		'kind':        'repository'
		'repoUrl':     source
		'description': description
		'language':    str_field(info, 'language')
		'visibility':  str_field(info, 'visibility')
		'lastPush':    field(info, 'pushed_at')
		'archived':    archived is bool && archived
		'matchedBy':   'explicit GitHub repository'
	})
	return {
		'identity':   json2.Any({
			'name':        json2.Any(name)
			'aliases':     []json2.Any{}
			'description': description
			'source':      'GitHub'
		})
		'components': [component]
		'meta':       {
			'sources': json2.Any([json2.Any(source)])
		}
	}
}
