module main

import hashish.testing
import json2
import os
import time

// Only the two reviewed source snapshots in this example may be compiled.
// The host separately limits the methods and synthetic caller.
const server_revision = 'sha256:899c58e64acff3819c1b9cf0817b88a5853f94d41795cb6283f85ae97869b3be'
const worker_revision = 'sha256:f844df9b0f2375feadb8972d8fd881b6d6b59bd81780d21058bf77a73e3f1a49'

fn permit(access testing.FacetAccess) i64 {
	if access.input.name != 'ext.billing' { return 0 }
	match access.input.kind {
		'server' {
			if access.input.digest != server_revision || access.members != ['review'] { return 0 }
		}
		'worker' {
			if access.input.digest != worker_revision || access.members != ['inspect', 'sections'] {
				return 0
			}
		}
		else { return 0 }
	}
	if access.operation == 'command' && (access.actor.kind != 'person' || access.actor.id != 'casey') {
		return 0
	}
	return time.now().unix() + 180
}

fn main() {
	root := os.join_path(@VMODROOT, 'examples', 'vroom', 'compiled-facets')
	opts := testing.FacetOptions{ import_roots: ['modules'] }
	mut builds := []testing.FacetBuild{}
	for input in testing.facet_inputs(root, 'plugins', .plugins, opts)! {
		if input.kind == 'server' {
			builds << testing.FacetBuild{ input: input, commands: ['review'] }
		} else {
			builds << testing.FacetBuild{
				input:    input
				sections: true
				tools:    [testing.FacetTool{
					name:        'inspect'
					replay_safe: true
					accept:      fn (args json2.Any) bool {
						return (args.as_map()['product'] or { return false }).str() == 'billing'
					}
				}]
			}
		}
	}
	loader := testing.compiled_facets(root, 'plugins', .plugins, builds, permit, opts)!
	loader.run_checked(review_billing) or {
		eprintln(err.msg())
		exit(1)
	}
}

fn review_billing(loader testing.FacetLoader) ! {
	api := loader.server_plugin('billing')!
	worker := loader.plugin_facet('billing', 'worker')!
	host := testing.test_server(testing.Options{ plugins: [
		testing.test_model_provider(),
		api,
	] })!
	defer { host.close() or { panic(err) } }
	reader := 'Bearer ' + host.token('person', 'reader')!
	if _ := host.command(reader, 'review', json2.null) { panic('Unexpected access') }
	println('Reader   |  Review denied.')
	user := 'Bearer ' + host.token('person', 'casey')!
	result := host.command(user, 'review', json2.null)!
	println('Casey    |  ' + result.as_map()['status']!.str())
	review := testing.test_plugin(worker, testing.Facet{ kind: 'worker', session: 'billing' })!
	defer { review.close() or { panic(err) } }
	answer := review.isolated_tool('inspect', 'release-1', {
		'product': json2.Any('billing')
	})!
	println('Worker   |  ' + answer.as_map()['text']!.str())
	h := testing.test_harness(host, testing.HarnessOptions{ plugins: ['ext.billing'] })!
	call := testing.call_answer('inspect', {
		'product': json2.Any('billing')
	})!
	h.respond([call, 'Recorded'])!
	h.submit('release', 'Check Billing')!
	h.step()!
	h.restart()!
	h.settle('release')!
	println('Recovery |  ' + h.results()!.last().text)
}
