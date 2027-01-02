module testing

import hashish.internal.roomlocale
import json2

struct CatalogSamples {
	suites []SuiteSamples
}

struct SuiteSamples {
	namespace string
	samples   map[string][]json2.Any
	count     int
}

fn test_all_bundled_keys_render_and_accept_replacement() ! {
	source := $embed_file('@VMODROOT/hashish/internal/roomlocale/testdata/phrases.json').to_string()
	fixture := json2.decode[CatalogSamples](source)!
	bundle := roomlocale.plugin_bundle()!
	mut keys := 0
	mut names := []string{}
	for suite in fixture.suites {
		base := bundle.catalog(suite.namespace)!
		count := check_catalog(base.native, base.arities, suite.samples)!
		assert count == suite.count
		keys += count
		names << suite.namespace
	}
	assert keys == 1611
	assert names.sorted() == bundle.namespaces()
	println('${keys} native labels and ${keys} replacement labels')
}

fn test_author_catalog_rejects_missing_text_bad_arity_and_unknown_samples() ! {
	base := MessageCatalog{
		plugin:    'product'
		namespace: 'product.overview'
		locale:    'de'
		messages:  {'heading': 'Übersicht'}
		functions: {'total': CatalogFunction(fn (_ string, args []json2.Any) !string {
			if args.len != 1 { return error('missing argument') }
			return 'Anzahl ' + args[0].str()
		})}
	}
	assert check_catalog(base, {'total': 1}, {})! == 2
	assert check_catalog(base, {'total': 1}, {'total': [json2.Any(3)]})! == 2
	for bad in [{'heading': ''}, {'heading': 'heading'}, {'total': 'Duplicate'}] {
		if _ := check_catalog(MessageCatalog{...base, messages: bad}, {'total': 1}, {}) {
			assert false
		}
	}
	for args in [{'total': 33}, {'other': 1}, {'total': 0}, {'total': -1}] {
		if _ := check_catalog(base, args, {}) { assert false }
	}
	if _ := check_catalog(base, {'total': 1}, {'missing': [json2.Any(1)]}) { assert false }
	if _ := check_catalog(base, {'total': 1}, {'total': []json2.Any{}}) { assert false }
	if _ := check_catalog(MessageCatalog{...base, patch: true}, {'total': 1}, {}) { assert false }
}
