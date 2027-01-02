module roomcoding

import hashish.internal.roomregistry
import json2
import os
import time

struct RouteFixture {
	revision string
	pieces   []Parsed
	reveal   []Reveal
	dialogs  []Close
}

struct Parsed {
	piece     []string
	valid     bool
	value     Route
	inner     []string
	formatted []string
}

struct Reveal {
	session   string
	drawn     Route
	kind      string
	target    string
	workspace string
	face      string
	app       string
	piece     []string
	entry     i64
}

struct Close {
	open  string
	which string
	next  string
}

fn test_coding_app_and_dialog_suites() ! {
	src := json2.decode[RouteFixture]($embed_file('testdata/pi-routes.json').to_string())!
	assert src.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert src.pieces.len == 61 && src.reveal.len == 12 && src.dialogs.len == 3
	for p in src.pieces {
		if r := route(p.piece) {
			assert p.valid, p.piece.str()
			assert r == Route{ ...p.value, inner: p.inner }
			mut prefix := r.prefix() or { return error('missing prefix') }
			assert prefix == p.formatted
			prefix << r.inner
			assert route(prefix)? == r
		} else {
			assert !p.valid, p.piece.str()
		}
	}
	for x in src.reveal {
		page := roomregistry.PageRoute{
			kind:   x.kind
			target: roomregistry.PageTarget{ kind: x.target, workspace: x.workspace }
			face:   roomregistry.PageFace{ kind: x.face, id: x.app }
			piece:  x.piece
		}
		got := x.drawn.addressed_message(x.session, page) or { i64(0) }
		assert got == x.entry
	}
	for x in src.dialogs {
		assert close_dialog(x.open, x.which) == x.next
	}
	println('Pi Coding: ${src.pieces.len} route parses, ${src.reveal.len} reveal checks, ${src.dialogs.len} dialog updates')
}

fn test_page_address_and_coding_route_must_agree() ! {
	url := '/w/pi/review/-/~c/7/~entry/321?app=pi.coding.app'
	address := roomregistry.page_link(url).route
	drawn := route(address.piece) or { return error('invalid page') }
	assert drawn.kind == 'message'
	assert drawn.addressed_message('review', address)? == 321
	assert drawn.addressed_message('other', address) == none
	for changed in [url.replace('/7/', '/8/'), url.replace('321', '0321'), url.replace('321', '322'),
		url.replace('pi.coding.app', 'pi.other.app'), url.replace('/review/', '/other/'),
		url.replace('/7/', '/../')] {
		assert drawn.addressed_message('review', roomregistry.page_link(changed).route) == none
	}
	assert Route{ kind: 'message', conversation: '00', entry: 1 }.prefix() == none
	assert Route{ kind: 'message', conversation: '1', entry: 9007199254740992 }.prefix() == none
	if os.getenv('HASHISH_CODING_ROUTES_BENCH') == '1' {
		for i in 0 .. 1100 {
			mut watch := time.new_stopwatch()
			entry := drawn.addressed_message('review', roomregistry.page_link(url).route) or { return error('missing entry') }
			ns := watch.elapsed().nanoseconds()
			assert entry == 321
			if i >= 100 { println('ns,${ns}') }
		}
	}
}
