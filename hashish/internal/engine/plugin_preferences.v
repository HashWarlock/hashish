module engine

import hashish.internal.model { field, str_field }
import hashish.internal.roomplugins
import hashish.internal.schema { schema_integer }
import json2

// Private interactive preferences never enter the product definition,
// shared context, or a model's CLI or MCP view.
fn (h Harness) plugin_settings(host Host, skills map[string]string) json2.Any {
	product := h.broker.product_id
	return host.settings.snapshot().preference_inventory(h.root, product, host.user, skills) or {
		roomplugins.unavailable_preferences(product)
	}
}

fn (session MapSession) handle_plugin_settings(tool string, product string,
	request map[string]json2.Any) !json2.Any {
	for source in session.sources {
		if product != source.product { continue }
		if source.host.user != session.sources[0].host.user { return error('Map user changed') }
		return source.host.call(source.root, Operation{
			action:  'map.' + tool
			request: request
		}) or {
			if err.msg().starts_with(roomplugins.preference_conflict + ' (trace ') {
				return error(roomplugins.preference_conflict)
			}
			return error('Plugin settings unavailable. Refresh the product and check access.')
		}
	}
	return error('Unknown map request')
}

fn (h Harness) plugin_preferences(host Host, op Operation, skills map[string]string) !json2.Any {
	if 'vroom.read' !in skills || host.user == '' {
		return error('Vroom access denied')
	}
	product := h.broker.product_id
	args := field(op.request, 'args').as_map()
	if op.action == 'map.plugins.read' && args.len == 0 {
		return host.settings.snapshot().preference_inventory(h.root, product, host.user, skills)!
	}
	revision, outside := schema_integer(field(args, 'revision'))
	names := field(args, 'plugins')
	on := field(args, 'on')
	if op.action !in ['map.plugins.preview', 'map.plugins.save'] || args.len != 3
		|| outside != 0 || revision < 0 || revision > 2147483647 || on !is bool
		|| names !is []json2.Any || names.as_array().len !in 1 .. 129 {
		return error('Invalid plugin preference request')
	}
	mut targets := []string{}
	for item in names.as_array() {
		if item !is string { return error('Invalid plugin name') }
		targets << item.str()
	}
	return host.settings.change_preferences(h.root, product, host.user, skills, int(revision),
		targets, on.bool(), op.action == 'map.plugins.save')!
}

// Check after resolving the existing skill. A hidden button alone cannot
// suppress an operation from another tab. Ordinary file access and reading
// previously published comments remain independent of review authoring.
fn (h Harness) check_interactive_feature(host Host, tool string, args map[string]json2.Any,
	skills map[string]string) ! {
	name := if tool == 'vroom.read' && 'query' in args {
		'pi.search'
	} else if tool == 'vroom.context' || (tool == 'vroom.write' && str_field(args, 'action') in ['compact', 'draft_summary', 'cancel_summary', 'set_compaction']) {
		'pi.context'
	} else if tool == 'vroom.write' && str_field(args, 'action') in ['comment_file', 'edit_file'] {
		'pi.markdown-documents'
	} else {
		return
	}
	if !host.settings.snapshot().feature_enabled(h.root, h.broker.product_id, host.user, name, tool in skills)! {
		return error('Vroom feature disabled')
	}
}
