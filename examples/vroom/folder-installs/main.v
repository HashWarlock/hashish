module main

import hashish
import os
import rand

const user = 'sha256:' + 'a'.repeat(64)
const room = '00000000-0000-0000-0000-000000000001'

// Synthetic permission. A production host checks the current broker grant,
// room membership and role generation for the operator-selected directory.
fn allow(scope hashish.VroomInstallScope) hashish.VroomInstallGrant {
	return hashish.VroomInstallGrant{
		member:     scope.principal == user && scope.product == 'billing' && scope.room == room
		active:     true
		approved:   scope.layer == 'plugins' && scope.plugins == ['billing.release']
		generation: 1
		expires_ms: 4102444800000
	}
}

fn prepare(input hashish.VroomInstallBuild) !string {
	if input.plugin != 'billing.release' || input.facets != ['server'] {
		return error('Unexpected plugin')
	}
	return match input.versions['checks'] {
		'1.0.0' { 'checks-1' }
		'1.3.0' { 'checks-2' }
		else { error('Unapproved checks version') }
	}
}

fn show(reference string) ! {
	version := match reference {
		'checks-1' { '1.0.0' }
		'checks-2' { '1.3.0' }
		else { return error('No active release check') }
	}
	println('Billing  |  Release checks use ${version}.')
}

// Model the folder owner's completed install using local metadata only.
fn installed(dir string, version string) ! {
	lib := os.join_path(dir, 'node_modules', 'checks')
	os.mkdir_all(lib)!
	os.write_file(os.join_path(lib, 'package.json'), '{"version":"${version}"}')!
	os.write_file(os.join_path(dir, 'package-lock.json'),
		'{"lockfileVersion":3,"packages":{"":{"dependencies":{"checks":"${version}"}}}}')!
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-billing-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'plugins', 'release')
	installed(dir, '1.0.0')!
	os.write_file(os.join_path(dir, 'plugin.json'),
		'{"name":"billing.release","title":"Release","version":"1","description":"Billing checks"}')!
	os.write_file(os.join_path(dir, 'server.ts'), '// discovery marker only')!
	manifest := os.join_path(dir, 'package.json')
	os.write_file(manifest, '{"dependencies":{"checks":"1.0.0"}}')!
	scope := hashish.VroomInstallScope{
		principal: user
		product:   'billing'
		room:      room
		layer:     'plugins'
		plugins:   ['billing.release']
	}
	host, first := hashish.stage_vroom_folder_installs(root, scope, allow, prepare)!
	defer { host.close() or {} }
	show(first.states[0].reference)!
	os.write_file(manifest, '{"dependencies":{"checks":"1.3.0"}}')!
	pending := host.apply()!
	if pending.states[0].next != 'apply' || pending.states[0].reference != first.states[0].reference {
		panic('An unfinished update replaced the active check')
	}
	println('Billing  |  Waiting for a matching lockfile.')
	installed(dir, '1.3.0')!
	show(host.apply()!.states[0].reference)!
}
