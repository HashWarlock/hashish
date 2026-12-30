module roomplugins

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.schema
import json2

struct PagePart {
	plugin string
	view   ComponentView
}

fn page_public_text(value string) bool {
	return utf8.validate_str(value) && !value.bytes().any(it < 32 || it == 127)
		&& !value.to_lower().contains('bearer ')
}

// The production browser receives text, never the fixture HTML, setup
// errors, implementation digests, worker handles or grant identifiers.
fn (frame PageResult) public_parts() ![]json2.Any {
	mut parts := []json2.Any{}
	mut used := 0
	for part in frame.parts {
		if !failure_label(part.plugin) || !page_public_text(part.view.title) {
			return error(report_denied)
		}
		mut bytes := part.plugin.len + part.view.title.len
		for line in part.view.lines {
			if !page_public_text(line) { return error(report_denied) }
			bytes += line.len
		}
		if !contracts.product_page_space(parts.len, used, bytes) { return error(report_denied) }
		used += bytes
		parts << json2.Any({
			'plugin': json2.Any(part.plugin)
			'title':  part.view.title
			'lines':  model.strings_any(part.view.lines)
		})
	}
	return parts
}

// A built-in map component can only see the already-authorized room
// summaries. It never loads a transcript, a pin body or another product.
fn context_counts(product string, rooms []json2.Any) !ComponentView {
	mut active := 0
	mut messages, mut pins := i64(0), i64(0)
	for item in rooms {
		if item !is map[string]json2.Any { return error(report_denied) }
		room := item.as_map()
		if model.str_field(room, 'product') != product || model.field(room, 'archived') !is bool {
			return error(report_denied)
		}
		if model.field(room, 'archived').bool() { continue }
		active++
		messages = contracts.product_page_count(messages, page_count(room, 'messageCount')!)
		pins = contracts.product_page_count(pins, page_count(room, 'pinCount')!)
		if pins < 0 || messages < 0 { return error(report_denied) }
	}
	title := if active == 1 { '1 active Vroom' } else { '${active} active Vrooms' }
	label := if messages == 1 { '1 message' } else { '${messages} messages' }
	saved := if pins == 1 { '1 pin' } else { '${pins} pins' }
	return ComponentView{title, [label + ' · ' + saved]}
}

fn page_count(room map[string]json2.Any, key string) !i64 {
	value, outside := schema.schema_integer(model.field(room, key))
	if outside != 0 { return error(report_denied) }
	return value
}

// Compiled into Vroom. The release identity is fixed by the host and
// cannot be provided in a product, plugin manifest or browser request.
pub fn context_page(product string, rooms []json2.Any, inventory json2.Any, viewer bool, context bool) ![]json2.Any {
	if rooms.len == 0 || inventory !is map[string]json2.Any { return []json2.Any{} }
	info := inventory.as_map()
	active := model.str_field(info, 'product') == product && model.str_field(info, 'status') == 'inventory'
	states := model.field(info, 'states').as_array()
	mut found := false
	for entry in states {
		state := entry.as_map()
		if model.str_field(state, 'name') != 'pi.context' { continue }
		if found || !contracts.product_page_context(viewer, context, active, model.field(state, 'on') == json2.Any(true), model.field(state, 'available') == json2.Any(true)) {
			return []json2.Any{}
		}
		found = true
	}
	if !found { return []json2.Any{} }
	script := PageScript{'pi.context', model.sha('hashish/vroom/context-counts/1')}
	mut root := page_root(fn [script] (item PageScript) i64 {
		return if script == item { i64(1) } else { i64(0) }
	}, fn [script, product, rooms] (item PageScript) ComponentLoad {
		if script != item { return ComponentLoad{} }
		return ComponentLoad{
			component: PageComponent{
				view:  fn [product, rooms] () !ComponentView {
					return context_counts(product, rooms)!
				}
				close: fn () {}
			}
		}
	})
	defer { root.close() }
	frame := root.refresh(PageSet{true, [script]})!
	return frame.public_parts()!
}
