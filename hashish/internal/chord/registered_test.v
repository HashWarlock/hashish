module chord

import hashish.internal.model { field, parse_json, sha, str_field }
import time

fn test_registered_wrapper_matches_pinned_chord_and_has_its_own_integrity() ! {
	index := parse_json($embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-registered.json').to_string())!.as_map()
	assert str_field(index, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(index, 'cases').as_array()
	assert cases.len == 16
	for raw in cases {
		row := raw.as_map()
		entry := field(row, 'entry').as_map()
		name := str_field(entry, 'name')
		code := str_field(row, 'source')
		digest := str_field(entry, 'digest')
		url := str_field(entry, 'url')
		assets := registered_scripts([FacetPin{name, digest}], [FacetScript{name, code}])!
		script := assets.fetch(true, 'GET', url) or { return error('Missing script') }
		assert script == str_field(row, 'wrapper')
		book := parse_json(assets.manifest())!.as_array()
		assert book.len == 1
		metadata := book[0].as_map()
		assert metadata.len == 4
		for key in ['name', 'url', 'digest'] {
			assert str_field(metadata, key) == str_field(entry, key)
		}
		assert (str_field(metadata, 'integrity') == str_field(entry, 'integrity')) ==
			(script == str_field(row, 'actual'))
	}
}

fn deny_facets(pins []FacetPin, sources []FacetScript) {
	if _ := registered_scripts(pins, sources) {
		assert false, 'Published an unapproved facet'
	}
}

fn test_only_matching_approved_assets_are_published_as_one_set() ! {
	a := FacetScript{'one.web', '(function(){})'}
	b := FacetScript{'two.web', '(function(a){})'}
	p := FacetPin{a.plugin, sha(a.source)}
	q := FacetPin{b.plugin, sha(b.source)}
	assets := registered_scripts([p, q], [b, a])!
	assert assets.entries.len == 2
	assert assets.bodies.len == 2
	assert registered_scripts([], [])!.manifest() == '[]'
	deny_facets([p], [])
	deny_facets([], [a])
	deny_facets([p, p], [a, a])
	deny_facets([p, q], [a, a])
	deny_facets([p, q], [a, FacetScript{b.plugin, a.source}])
	deny_facets([p], [FacetScript{b.plugin, a.source}])
	deny_facets([q], [FacetScript{b.plugin, b.source + ' '}])
	deny_facets([FacetPin{a.plugin, p.digest.to_upper()}], [a])
	deny_facets([FacetPin{a.plugin, 'sha256:1'}], [a])
	for name in ['', 'one', '.web', 'one.', 'one..web', 'a...b', 'A.page', 'a.b/c',
		'../web', 'a.b?tag', 'a.b#fragment', 'a.b\\x', 'a.b"c', 'a.b\nc', 'a.' + 'b'.repeat(127)] {
		deny_facets([FacetPin{name, p.digest}], [FacetScript{name, a.source}])
	}
	for code in ['', 'x\x00', [u8(255)].bytestr(), 'x'.repeat(1048577)] {
		deny_facets([FacetPin{a.plugin, sha(code)}], [FacetScript{a.plugin, code}])
	}
	mut pins := []FacetPin{}
	mut sources := []FacetScript{}
	for i in 0 .. 65 {
		name := 'part.f' + i.str()
		pins << FacetPin{name, p.digest}
		sources << FacetScript{name, a.source}
	}
	assert registered_scripts(pins[..64], sources[..64])!.entries.len == 64
	deny_facets(pins, sources)
}

fn test_measure_facet_publication_and_lookup() ! {
	source := $embed_file('@VMODROOT/hashish/internal/canvas/components.js').to_string()
	scripts := [FacetScript{'vroom.components', source}]
	pins := [FacetPin{scripts[0].plugin, sha(source)}]
	url := '/facets/vroom.components/' + pins[0].digest[7..] + '.js'
	mut publication := []i64{}
	mut lookup := []i64{}
	for i in 0 .. 110 {
		stamp := time.new_stopwatch()
		set := registered_scripts(pins, scripts)!
		manifest := set.manifest()
		created := stamp.elapsed().nanoseconds()
		assert manifest.contains(url)
		mut delivered := 0
		timer := time.new_stopwatch()
		for _ in 0 .. 1000 {
			script := set.fetch(true, 'GET', url) or { return error('Missing facet') }
			delivered += script.len
		}
		elapsed := timer.elapsed().nanoseconds()
		assert delivered > source.len * 1000
		if i < 10 { continue }
		publication << created
		lookup << elapsed
	}
	publication.sort()
	lookup.sort()
	println('100 single facet publications in ns p50=${publication[49]} p95=${publication[94]} p99=${publication[98]}')
	println('100 batches of 1000 lookups in ns p50=${lookup[49]} p95=${lookup[94]} p99=${lookup[98]}')
}
