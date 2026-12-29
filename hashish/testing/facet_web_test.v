module testing

import hashish.internal.model
import os
import time

const web_fixture_source = 'module main

pub fn permits(status int) bool {
	return status == 1
}

fn main() {}
'

@[heap]
struct WebGrants {
	input       FacetInput
	export_list []string = ['permits']
mut:
	compile bool = true
	publish bool = true
	deliver bool = true
	checks  int
	sends   int
	change  string
}

fn (mut g WebGrants) permit() FacetPermit {
	return fn [mut g] (access FacetAccess) i64 {
		if access.input != g.input || access.members != g.export_list { return 0 }
		match access.operation {
			'compile' {
				g.checks++
				if !g.compile || access.image != '' { return 0 }
			}
			'publish' {
				if !g.publish || !model.valid_digest(access.image) { return 0 }
			}
			'web' {
				g.sends++
				if !g.deliver || !model.valid_digest(access.image) { return 0 }
				if g.change.len > 0 {
					os.write_file(g.change, 'module changed\n') or { return 0 }
				}
			}
			else { return 0 }
		}
		return time.now().unix() + 180
	}
}

fn web_checkout() !Tree {
	t := make_tree()!
	root := os.join_path(t.dirs.root, 'apps', 'review')
	put_source(os.join_path(root, 'plugin.json'), '{"name":"ext.review","title":"Review","description":"Synthetic release review.","version":"1"}')!
	put_source(os.join_path(root, 'web.v'), web_fixture_source)!
	return t
}

fn no_web(loader FacetLoader) {
	if _ := loader.web_facet('review') {
		assert false
	} else {
		assert err.msg() == unavailable
	}
}

fn test_web_facet_grants_checked_freshly_and_cached_bytes_isolated() ! {
	tree := web_checkout()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	entry := os.join_path(root, 'apps', 'review', 'web.v')
	inputs := facet_inputs(root, 'apps', .plugins)!
	assert inputs.len == 1 && inputs[0].kind == 'web'
	input := inputs.first()
	mut grants := &WebGrants{ input: input }
	build := FacetBuild{ input: input, exports: ['permits'] }
	loader := compiled_facets(root, 'apps', .plugins, [build], grants.permit())!
	defer { loader.close() }
	grants.compile = false
	no_web(loader)
	assert grants.sends == 0
	grants.compile = true
	grants.publish = false
	no_web(loader)
	assert grants.sends == 0
	grants.publish = true
	grants.deliver = false
	no_web(loader)
	assert grants.sends == 1
	n := grants.checks
	grants.compile = false
	grants.deliver = true
	web := loader.web_facet('review')!
	assert web.name == 'ext.review' && web.exports == ['permits']
	assert web.digest == model.sha(web.bytes.bytestr())
	assert web.bytes.len > 8 && web.bytes.len <= 1048576
	assert inspect_web(web.bytes, web.exports)! == 1
	for i in [0, 1, 7, 8, 9, 10, web.bytes.len - 1] {
		if _ := inspect_web(web.bytes[..i], web.exports) {
			assert false
		}
	}
	for extra in [[u8(2), 0], [u8(8), 1, 0], [u8(7), 0], [u8(0), 128], [u8(0), 255, 255, 255, 255,
		31], [u8(0), 255, 255, 255, 255, 15]] {
		mut malformed := web.bytes.clone()
		malformed << extra
		if _ := inspect_web(malformed, web.exports) {
			assert false
		}
	}
	if _ := inspect_web(web.bytes, ['other']) {
		assert false
	}
	if _ := inspect_web(web.bytes, ['permits', 'unknown']) {
		assert false
	}
	mut changed := web.bytes.clone()
	changed[0] = 9
	another := loader.web_facet('review')!
	assert another.bytes == web.bytes && another.bytes != changed && another.digest == web.digest && another.exports == ['permits']
	if _ := loader.plugin_facet('review', 'web') {
		assert false
	}
	if _ := loader.server_plugin('review') {
		assert false
	}
	assert loader.worker_scripts()!.len == 0
	grants.publish = false
	no_web(loader)
	grants.publish = true
	grants.deliver = false
	no_web(loader)
	grants.deliver = true
	grants.change = entry
	no_web(loader)
	assert loader.changed_inputs()!.any(it.ends_with('web.v'))
	grants.change = ''
	os.write_file(entry, web_fixture_source)!
	assert loader.web_facet('review')!.digest == web.digest
	assert grants.checks == n
	loader.close_checked()!
	no_web(loader)
	println('Web fixture checked publication, delivery, retry, editing, closure and truncated images.')
}

fn test_web_build_denies_ambiguous_members_and_hidden_exports() ! {
	tree := web_checkout()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	input := facet_inputs(root, 'apps', .plugins)![0]
	mut grants := &WebGrants{ input: input }
	for build in [
		FacetBuild{ input: input },
		FacetBuild{ input: input, exports: ['permits'], sections: true },
		FacetBuild{ input: input, exports: ['permits'], commands: ['run'] },
		FacetBuild{ input: input, exports: ['permits', 'permits'] },
		FacetBuild{ input: input, exports: ['memory'] },
		FacetBuild{ input: input, exports: ['main'] },
		FacetBuild{ input: input, exports: ['bad-name'] },
		FacetBuild{ input: input, exports: ['a.b'] },
		FacetBuild{ input: FacetInput{ ...input, kind: 'worker' }, exports: ['permits'] },
	] {
		if _ := reviewed_build(build, grants.permit()) {
			assert false
		}
	}
	assert grants.checks == 0
	os.write_file(os.join_path(root, 'apps', 'review', 'web.v'), web_fixture_source + '\npub fn hidden() int { return 7 }\n')!
	next := facet_inputs(root, 'apps', .plugins)![0]
	mut fresh := &WebGrants{ input: next }
	loader := compiled_facets(root, 'apps', .plugins, [FacetBuild{ input: next, exports: ['permits'] }], fresh.permit())!
	defer { loader.close() }
	no_web(loader)
	assert fresh.checks >= 1 && fresh.sends == 0
	assert loader.changed_inputs()!.len == 0
	// The same input must compile successfully once both functions
	// are approved. A compiler failure must not pass the negative test.
	entries := ['permits', 'hidden']
	mut both := &WebGrants{ input: next, export_list: entries }
	reviewed := compiled_facets(root, 'apps', .plugins, [FacetBuild{ input: next, exports: entries }], both.permit())!
	defer { reviewed.close() }
	image := reviewed.web_facet('review')!
	assert image.exports == entries && inspect_web(image.bytes, entries)! == 2
	if _ := inspect_web(image.bytes, ['permits']) {
		assert false
	}
	assert both.sends == 1
	println('Denied the undeclared second export and accepted both functions after review.')
}
