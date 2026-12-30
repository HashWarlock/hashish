module main

import crypto.sha256
import hashish
import os
import rand

fn digest(name string) string {
	return 'sha256:' + sha256.hexhash(name)
}

// A real host resolves these digests from its approved release manifest.
fn publication(version string) string {
	return '{"plugins":[{"plugin":"release","root":"local","base":false,"approved":true,"single":false,"manifest":"{\\"name\\":\\"team.release\\",\\"title\\":\\"Release\\",\\"version\\":\\"1\\",\\"description\\":\\"Review\\"}","facets":{"web":"${digest(version)}"}}],"problems":[]}'
}

fn approve(name string, version string) i64 {
	if name != 'release' || version !in [digest('draft'), digest('ready')] { return 0 }
	return 1
}

fn component(name string, version string) !hashish.VroomPageComponent {
	if approve(name, version) == 0 { return error('Unknown component') }
	state := if version == digest('ready') { 'Approved' } else { 'Under review' }
	return hashish.VroomPageComponent{
		view:  fn [state] () !hashish.VroomPageContent {
			return hashish.VroomPageContent{ title: 'Checkout API', lines: [state] }
		}
		close: fn () {}
	}
}

@[heap]
struct Reader {
mut:
	grant i64 = 1
}

fn main() {
	run_demo() or { panic(err) }
}

fn run_demo() ! {
	root := os.join_path(os.temp_dir(), 'vroom-page-example-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	// Synthetic identities and a local web-only deployment for this example.
	base := hashish.open_vroom_plugin_deployment(root, 'checkout', digest('owner'), fn () i64 {
		return 1
	},
		fn (_ string) !string { return '{"failed":[]}' }, publication('draft'))!
	defer { base.close() }
	base.start_web()!
	mut reader := &Reader{}
	page := hashish.mount_vroom_page(base, 'checkout', digest('person'), fn [reader] () i64 {
		return reader.grant
	},
		approve, component)!
	defer { page.close() }
	for version in ['draft', 'ready'] {
		if version == 'ready' { base.apply(base.inspect(publication(version))!, '', '')! }
		parts := page.refresh()!
		assert parts.len == 1
		part := parts.first().as_map()
		title := part['title'] or { return error('Missing title') }
		lines := part['lines'] or { return error('Missing lines') }
		println(title.str() + ' · ' + lines.as_array().first().str())
	}
	reader.grant = 0
	if _ := page.refresh() { return error('Unexpected access') }
	println('Access revoked')
}
