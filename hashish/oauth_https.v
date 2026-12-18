module hashish

import json2
import os
import strings
import time

struct OAuthRequest {
	url    string
	form   string
	bearer string
}

struct OAuthResponse {
	code int
	data map[string]json2.Any
}

const oauth_network = 'OAuth service unavailable. Check TLS, network and provider configuration.'

// System curl supplies native CA verification across platforms. Disable curlrc,
// redirects and URL globbing. Never include a grant or token in command arguments.
fn oauth_https(request OAuthRequest) !OAuthResponse {
	oauth_origin(request.url)!
	exe := os.find_abs_path_of_executable('curl') or { return error('Install curl to sign in') }
	mut args := ['--disable', '--silent', '--globoff', '--proto', '=https', '--max-time', '15',
		'--max-filesize', '262144', '--header', 'Accept: application/json', '--write-out',
		'\n%{http_code}', '--url', request.url]
	mut env := {
		'LC_ALL': 'C'
	}
	for key in ['SystemRoot', 'SYSTEMROOT', 'HTTPS_PROXY', 'https_proxy', 'ALL_PROXY', 'all_proxy',
		'NO_PROXY', 'no_proxy', 'CURL_CA_BUNDLE', 'SSL_CERT_FILE', 'SSL_CERT_DIR'] {
		if value := os.getenv_opt(key) { env[key] = value }
	}
	payload := if request.bearer != '' {
		'Authorization: Bearer ' + request.bearer
	} else {
		request.form
	}
	$if windows {
		// An environment expansion avoids leaving the child waiting for EOF
		// on Windows, where V has no portable stdin half-close operation.
		if payload != '' {
			env['HASHSTACK_HTTP_PAYLOAD'] = payload
			option := if request.bearer != '' { '--expand-header' } else { '--expand-data' }
			args << ['--variable', '%HASHSTACK_HTTP_PAYLOAD', option, '{{HASHSTACK_HTTP_PAYLOAD}}']
		}
	} $else {
		if payload != '' {
			option := if request.bearer != '' { '--header' } else { '--data-binary' }
			args << [option, '@-']
		}
	}
	mut p := os.new_process(exe)
	p.set_args(args)
	p.set_environment(env)
	p.set_redirect_stdio()
	p.run()
	defer { p.close() }
	if p.pid <= 0 { return error(oauth_network) }
	$if !windows {
		if payload != '' { p.stdin_write(payload) }
		os.fd_close(p.stdio_fd[0])
		p.stdio_fd[0] = -1
	}
	timer := time.new_stopwatch()
	mut body := strings.new_builder(2048)
	for p.is_alive() {
		if timer.elapsed() > 20 * time.second || body.len > 262148 {
			p.signal_kill()
			p.wait()
			return error(oauth_network)
		}
		block := p.stdout_read()
		p.stderr_read()
		if block.len == 0 {
			time.sleep(5 * time.millisecond)
		} else {
			body.write_string(block)
		}
	}
	p.wait()
	if p.code != 0 { return error(oauth_network) }
	body.write_string(p.stdout_slurp())
	if body.len > 262148 { return error(oauth_network) }
	response := body.str()
	status := response.all_after_last('\n')
	if status !in ['200', '400', '401', '403'] { return error(oauth_network) }
	if status in ['401', '403'] { return error(oauth_sign_in) }
	data := parse_json(response.all_before_last('\n')) or { return error(oauth_invalid) }
	if data !is map[string]json2.Any { return error(oauth_invalid) }
	return OAuthResponse{status.int(), data.as_map()}
}
