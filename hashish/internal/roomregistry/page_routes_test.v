module roomregistry

import json2

struct RouteCase {
	input     string
	route     PageRoute
	canonical string
	page      string
	modal     PageModal
	overlay   string
}

struct RouteName {
	value string
	valid bool
}

struct RouteRefusal {
	op    string
	piece []string
}

struct RouteChecks {
	revision  string
	checks    []string
	addresses []RouteCase
	names     []RouteName
	reserved  []string
	invalid   []RouteRefusal
}

fn test_all_pinned_page_routes() ! {
	source := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-page-routes.json').to_string()
	pi := json2.decode[RouteChecks](source)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.checks.len == 21 && pi.addresses.len == 112 && pi.names.len == 19 && pi.invalid.len == 12
	assert pi.reserved == page_reserved
	for row in pi.addresses {
		link := page_link(row.input)
		assert link.route == row.route, row.input
		assert link.page == row.page && link.modal == row.modal, row.input
		if row.canonical == '' {
			if _ := link.route.address() {
				assert false, row.input
			}
		} else {
			assert link.route.address()! == row.canonical, row.input
		}
		if row.overlay != '' {
			assert link.overlay(row.modal.id, row.modal.piece)! == row.overlay
		}
	}
	for row in pi.names {
		assert view_name(row.value) == row.valid
	}
	for row in pi.invalid {
		path := match row.op {
			'homePath' { '/' }
			'atPath' { '/at/w/pi' }
			'targetPath' { '/w/pi' }
			'modalRoutePath' {
				if _ := page_link('/').overlay('acme.sheet', row.piece) {
					assert false
				}
				continue
			}
			else { return error('unknown format') }
		}
		route := PageRoute{ ...page_link(path).route, piece: row.piece }
		if _ := route.address() {
			assert false
		}
	}
	println('PASS 112 addresses, 19 identifiers and 12 format refusals from all 21 Pi route callbacks')
}

fn test_private_page_routes() ! {
	for input in ['https://elsewhere/', '/\\elsewhere', '//elsewhere/', 'at/w/lab', '/w/a\n', '/w/a#key',
		'/w/a/../b', '/w/%2e', '/w/%ff', '/w/%c0%80', '/' + 'a'.repeat(65536)] {
		assert page_link(input).route.kind == 'unknown', input
	}
	for group in ['Acme/日本', 'A\\B', 'x\x00y', '~dev', 'é :%', 'x–😮'] {
		target := PageTarget{'group', 'work', group}
		route := PageRoute{ kind: 'at', target: target, piece: ['draft + edited', '4:15'] }
		path := route.address()!
		assert page_link(path).route == route, path
	}
	assert page_link('/w/pi?%61pp=a&app=b').route.face.id == 'a'
	assert page_link('/w/pi?%61pp=&view=a').route.kind == 'unknown'
	assert page_link('/w/pi?view=x&modal=z&modal=b').overlay('y', ['a/b'])! == '/w/pi?view=x&modal=y/a%2Fb'
	assert PageTarget{'thing', 'a/b', 'c'}.key()! != PageTarget{'thing', 'a', 'b/c'}.key()!
	if _ := page_link('/').overlay('x&key=foo', []) {
		assert false
	}
	if _ := PageRoute{ kind: 'home', face: PageFace{ kind: 'app', id: 'x&secret=1' } }.address() {
		assert false
	}
	println('PASS local address limits, Unicode, group separators, target keys and query isolation')
}
