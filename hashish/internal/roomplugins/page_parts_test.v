module roomplugins

import hashish.internal.model
import json2
import os
import time

const page_inventory = '{"status":"inventory","product":"checkout","states":[{"name":"pi.context","on":true,"available":true}]}'
const page_active = '{"product":"checkout","archived":false,"messageCount":4,"pinCount":1,"message":"private","pins":["content"]}'

fn test_product_summary_requires_enabled_context_and_only_counts_active_rooms() ! {
	inventory := model.parse_json(page_inventory)!
	room := model.parse_json(page_active)!
	archive := model.parse_json(page_active.replace('false', 'true'))!
	assert context_page('checkout', [], inventory, true, true)!.len == 0
	parts := context_page('checkout', [archive, room], inventory, true, true)!
	assert parts.len == 1
	part := parts[0].as_map()
	assert part.len == 3
	assert model.str_field(part, 'plugin') == 'pi.context'
	assert model.str_field(part, 'title') == '1 active Vroom'
	assert model.string_list(part, 'lines') == ['4 messages · 1 pin']
	assert !model.encode(parts).contains('private')
	both := context_page('checkout', [room, room], inventory, true, true)!
	assert model.str_field(both[0].as_map(), 'title') == '2 active Vrooms'
	assert model.string_list(both[0].as_map(), 'lines') == ['8 messages · 2 pins']
	assert context_page('checkout', [room], inventory, false, true)!.len == 0
	assert context_page('checkout', [room], inventory, true, false)!.len == 0
	for bad in [page_inventory.replace('true', 'false'), page_inventory.replace('checkout', 'other'),
		page_inventory.replace('inventory', 'disabled'),
		page_inventory.replace('pi.context', 'pi.search'),
		page_inventory.replace('"on":true', '"on":false'),
		page_inventory.replace(']}', ',{"name":"pi.context","on":true,"available":true}]}')] {
		assert context_page('checkout', [room], model.parse_json(bad)!, true, true)!.len == 0
	}
}

fn test_product_summary_rejects_malformed_rooms_and_counts_atomically() ! {
	inventory := model.parse_json(page_inventory)!
	room := model.parse_json(page_active)!
	for bad in ['false', '{}', page_active.replace('checkout', 'foreign'),
		page_active.replace('false', '"false"'), page_active.replace('4', '-1'),
		page_active.replace('4', '4.5'), page_active.replace('4', '"4"'),
		page_active.replace('4', '2147483648'), page_active.replace('1', 'null')] {
		assert context_page('checkout', [room, model.parse_json(bad)!], inventory, true, true)!.len == 0
	}
}

fn test_product_projection_refuses_unsafe_text_or_an_oversized_frame() ! {
	part := PagePart{'review', ComponentView{'<img>', ['<svg onload=call()>']}}
	fine := PageResult{ parts: []PagePart{len: 32, init: part} }
	assert fine.public_parts()!.len == 32
	for rejected in ['\nprivate', 'BEARER abc', '\x00', '\xff'] {
		for view in [ComponentView{rejected, []}, ComponentView{'Release', [rejected]}] {
			frame := PageResult{ parts: [part, PagePart{'review', view}] }
			if _ := frame.public_parts() {
				assert false
			}
		}
	}
	large := PagePart{'review', ComponentView{'title', ['x'.repeat(16384)]}}
	for frame in [PageResult{ parts: []PagePart{len: 33, init: part} },
		PageResult{ parts: []PagePart{len: 4, init: large} }] {
		if _ := frame.public_parts() {
			assert false
		}
	}
}

fn test_time_product_summary() ! {
	if os.getenv('HASHISH_PRODUCT_PAGE_BENCH') != '1' { return }
	inventory := model.parse_json(page_inventory)!
	room := model.parse_json(page_active)!
	rooms := []json2.Any{len: 100, init: room}
	mut samples := []i64{}
	for i in 0 .. 105 {
		clock := time.new_stopwatch()
		parts := context_page('checkout', rooms, inventory, true, true)!
		elapsed := clock.elapsed().microseconds()
		assert model.string_list(parts[0].as_map(), 'lines') == ['400 messages · 100 pins']
		if i >= 5 { samples << elapsed }
	}
	println('context_us=' + samples.str())
}
