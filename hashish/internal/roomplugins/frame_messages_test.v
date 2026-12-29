module roomplugins

import hashish.internal.model { field, parse_json, render, str_field }
import json2

struct FrameComparison {
	raw string
	expected string
}

struct FrameLimit {
	kind string
	len int
	accept bool
	error string
}

struct DebugPath {
	parts []string
	section string
	conversation string
	canonical []string
}

struct FrameReplay {
	revision string
	frames []FrameComparison
	limits []FrameLimit
	tests []string
	routes []DebugPath
	records []FrameComparison
}

fn frame_fixture() !FrameReplay {
	data := json2.decode[FrameReplay]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-widget-debug.json').to_string(),strict:true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn test_only_current_frame_can_reply_within_protocol_bounds() ! {
	data := frame_fixture()!
	assert data.frames.len == 80 && data.limits.len == 12
	for f in data.frames {
		raw := parse_json(f.raw)!
		id := if raw is map[string]json2.Any { str_field(raw,'id') } else { '' }
		binding := WidgetBinding{'current',true,id}
		got := widget_message(binding,'current',f.raw) or { assert f.expected == '';continue }
		assert f.expected != ''
		assert render(got,.canonical) == render(parse_json(f.expected)!,.canonical)
		if _ := widget_message(binding,'old',f.raw) { assert false }
		if _ := widget_message(WidgetBinding{'current',false,id},'current',f.raw) { assert false }
		if str_field(got.as_map(),'kind') == 'answer' {
			if _ := widget_message(WidgetBinding{'current',true,'unrelated'},'current',f.raw) { assert false }
		}
	}
	b := WidgetBinding{'current',true,'a'}
	for row in data.limits {
		end := if row.kind == 'change' { '"ops":['+'1,'.repeat(row.len-1)+'1]' }
			else { '"json":"'+'a'.repeat(row.len)+'"' }
		raw := '{"channel":"pi.html-widgets","id":"a","kind":"${row.kind}","ok":true,'+end+'}'
		got := widget_message(b,'current',raw) or { assert !row.accept;continue }
		assert row.accept
		if row.kind == 'answer' {
			answer := field(got.as_map(),'answer').as_map()
			assert field(answer,'ok').bool() == (row.error == '')
			assert str_field(answer,'error') == row.error
		}
	}
	for bad in ['{"channel":"pi.html-widgets","kind":"ready","kind":"ready"}',
		'{"channel":"pi.html-widgets","kind":"ready","extra":'+'['.repeat(65)+']'.repeat(65)+'}',
		'{"channel":"pi.html-widgets","kind":"change","id":"a","ops":{}}'] {
		if _ := widget_message(b,'current',bad) { assert false }
	}
}

fn test_debug_view_canonicalizes_routes_and_replaces_only_image_payloads() ! {
	data := frame_fixture()!
	assert data.tests.len == 6 && data.routes.len == 64 && data.records.len == 12
	for route in data.routes {
		v := debug_route(route.parts) or { assert route.section == '';continue }
		assert v.section == route.section && v.conversation == route.conversation
		assert v.segments()! == route.canonical
	}
	for row in data.records {
		assert render(debug_record(row.raw)!, .canonical) == render(parse_json(row.expected)!, .canonical)
	}
	if _ := debug_record('{"data":"a","data":"b"}') { assert false }
	if _ := debug_record('['.repeat(65)+']'.repeat(65)) { assert false }
	assert debug_record('"'+ 'a'.repeat(100000)+'"')!.str().len == 100000
}
