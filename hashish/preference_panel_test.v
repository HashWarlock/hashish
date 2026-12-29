module hashish

import hashish.internal.model { encode, field, parse_json, render, sha, str_field }
import json2

fn test_preference_panel_against_pinned_hook() ! {
	body := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-preference-contracts.json').to_string()
	pi := parse_json(body)!.as_map()
	assert str_field(pi, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	frames := field(pi, 'renders').as_array()
	assert frames.len == 17
	user := sha('leo')
	panel := new_vroom_preference_panel()
	for frame in frames {
		row := frame.as_map()
		key := str_field(row, 'key')
		current := field(row, 'current')
		shown := if current is json2.Null {
			panel.show(user, key, none)!
		} else {
			panel.show(user, key, current)!
		}
		assert encode(shown) == encode(field(row, 'shown')), encode(frame)
		want := field(row, 'submitted')
		if next := panel.prepare(user, key, field(row, 'next')) {
			assert render(next, .canonical) == render(want, .canonical), encode(frame)
		} else {
			assert want is json2.Null, encode(frame)
		}
	}
	println('Matched 17 Pi preference renders and setter outcomes, including disconnects and version changes.')
}

fn test_switching_person_or_signing_out_drops_the_value_and_setter() ! {
	panel := new_vroom_preference_panel()
	alias := panel
	leo := sha('leo')
	pat := sha('pat')
	key := 'pi.chrome.theme'
	wire := parse_json('{"version":1,"value":"dark"}')!
	assert panel.show(leo, key, wire)!.str() == 'dark'
	if _ := panel.prepare(pat, key, 'light') {
		assert false
	}
	if _ := panel.prepare(leo, 'pi.chrome.language', 'fr') {
		assert false
	}
	if _ := panel.prepare(leo, key, 'unknown') {
		assert false
	}
	assert panel.prepare(leo, key, 'light')!.as_map()['value']!.str() == 'light'
	assert panel.show(leo, key, none)!.str() == 'dark'
	if _ := alias.prepare(leo, key, 'light') {
		assert false
	}
	assert panel.show(pat, key, none)!.str() == 'system'
	assert panel.show(leo, key, none)!.str() == 'system'
	panel.show(leo, key, wire)!
	alias.forget()
	if _ := panel.prepare(leo, key, 'light') {
		assert false
	}
	assert panel.show(leo, key, none)!.str() == 'system'
	for malformed in ['[]', '{}', '{"value":"dark","version":1,"actor":"pat"}'] {
		panel.show(leo, key, wire)!
		if _ := panel.show(leo, key, parse_json(malformed)!) {
			assert false
		}
		if _ := alias.prepare(leo, key, 'light') {
			assert false
		}
		assert panel.show(leo, key, none)!.str() == 'system'
	}
	panel.show(leo, key, wire)!
	if _ := alias.show('', key, none) {
		assert false
	}
	assert panel.show(leo, key, none)!.str() == 'system'
	if _ := panel.show(leo, 'pi.unknown', wire) {
		assert false
	}
}
