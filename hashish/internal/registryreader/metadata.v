module registryreader

import crypto.rand
import hashish.internal.contracts
import hashish.internal.nativeprocess
import hashish.internal.roomplugins
import os
import strings
import time

// All paths are supplied by the trusted host. The default registry is
// public npm. A host running private fixtures may select a loopback port.
pub struct Tools {
pub:
	git               string
	node              string
	npm_cli           string
	git_ca_file       string
	loopback_npm_port int
}

const unavailable = 'Remote plugin source unavailable'

pub fn (tools Tools) read(q roomplugins.RemoteQuery) !string {
	dir := os.join_path(os.real_path(os.temp_dir()), 'vroom-metadata-' + rand.bytes(16)!.hex())
	os.mkdir(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	mut env := {
		'HOME':        dir
		'USERPROFILE': dir
		'TEMP':        dir
		'TMP':         dir
		'TMPDIR':      dir
		'LC_ALL':      'C'
	}
	if q.npm_name != '' {
		if tools.loopback_npm_port !in 0 .. 65536 { return error(unavailable) }
		env['npm_config_registry'] = if tools.loopback_npm_port == 0 {
			'https://registry.npmjs.org/'
		} else {
			'http://127.0.0.1:${tools.loopback_npm_port}/'
		}
		env['npm_config_cache'] = os.join_path(dir, 'cache')
		env['npm_config_userconfig'] = os.join_path(dir, 'user-config')
		env['npm_config_globalconfig'] = os.join_path(dir, 'global-config')
		env['npm_config_ignore_scripts'] = 'true'
		env['npm_config_update_notifier'] = 'false'
		env['npm_config_fetch_retries'] = '0'
		return capture(tools.node, [tools.npm_cli, 'view', '--json', '--', q.npm_name + '@' + q.want,
			'name', 'version', 'peerDependencies'], env, dir)
	}
	env['GIT_CEILING_DIRECTORIES'] = os.dir(dir)
	env['GIT_CONFIG_NOSYSTEM'] = '1'
	env['GIT_CONFIG_GLOBAL'] = os.join_path(dir, 'git-config')
	env['GIT_ALLOW_PROTOCOL'] = 'https'
	env['GIT_TERMINAL_PROMPT'] = '0'
	env['GIT_NO_LAZY_FETCH'] = '1'
	if tools.git_ca_file != '' {
		if !os.is_abs_path(tools.git_ca_file) || !os.is_file(tools.git_ca_file) {
			return error(unavailable)
		}
		env['GIT_SSL_CAINFO'] = tools.git_ca_file
	}
	mut argv := ['--no-pager', '-c', 'credential.helper=', '-c', 'http.followRedirects=false',
		'ls-remote', '--', q.url]
	argv << q.refs
	return capture(tools.git, argv, env, dir)
}

fn capture(program string, args []string, env map[string]string, dir string) !string {
	clock := time.new_stopwatch()
	mut child := nativeprocess.launch_metadata(program, args, env, dir)!
	defer { child.close() }
	child.shutdown()
	mut output := strings.new_builder(4096)
	mut diagnostics := 0
	for {
		alive, chunk, count := child.poll()!
		diagnostics += count
		if !contracts.source_readable(clock.elapsed().milliseconds(), diagnostics, output.len, chunk.len) {
			return error(unavailable)
		}
		output.write_string(chunk)
		if !alive {
			if child.finish() != 0 { return error(unavailable) }
			return output.str()
		}
		if chunk.len == 0 && count == 0 { time.sleep(time.millisecond) }
	}
	return error(unavailable)
}
