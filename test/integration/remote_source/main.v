module main

import hashish
import os
import time

// The integration runner owns both loopback listeners and the test CA.
// Never take a source URL, package or Git ref from the process environment.
fn main() {
	if os.args.len != 7 { panic('expected Git, Node, npm CLI, test CA and two loopback ports') }
	tools := hashish.VroomSourceTools{
		git:               os.args[1]
		node:              os.args[2]
		npm_cli:           os.args[3]
		git_ca_file:       os.args[4]
		loopback_npm_port: os.args[5].int()
	}
	port := os.args[6].int()
	if port !in 1 .. 65536 || tools.loopback_npm_port !in 1 .. 65536 {
		panic('missing test listener')
	}
	server := '127.0.0.1:${port}'
	grant := hashish.VroomRemoteGrant{
		member:     true
		active:     true
		approved:   true
		generation: 1
		expires_ms: time.now().unix_milli() + 120000
		allow:      ['npm:billing', 'npm:missing', 'git:' + server + '/releases/*']
	}
	for request in ['npm:billing@^1.0.0', 'npm:billing', 'npm:missing', 'npm:private',
		'git:${server}/releases/app', 'git:${server}/releases/app@v1',
		'git:${server}/releases/app@heads/next', 'git:${server}/releases/app@missing',
		'git:${server}/releases/private'] {
		scope := hashish.VroomRemoteScope{
			principal:    'sha256:' + 'a'.repeat(64)
			product:      'inventory'
			room:         '00000000-0000-0000-0000-000000000001'
			request:      request
			roam_version: '1.12.5'
		}
		result := hashish.resolve_vroom_source(scope, fn [grant] (_ hashish.VroomRemoteScope) hashish.VroomRemoteGrant {
			return grant
		}, tools) or {
			println(err.msg())
			continue
		}
		println(result.origin + ' ' + result.version)
	}
}
