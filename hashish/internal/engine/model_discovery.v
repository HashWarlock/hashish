module engine

import encoding.utf8
import hashish.internal.model { digest, field, read_arguments, str_field, string_list, strings_any }
import hashish.internal.toolsearch
import json2

// Distinguish a withdrawn offer from an unavailable store or principal.
// A due prompt whose reviewed list has changed must leave the wake queue.
struct DiscoveryChanged {
	Error
}

fn (_ DiscoveryChanged) msg() string {
	return 'Review available catalog tools again'
}

// Match the SDK's model text limits before a user approves an offer.
fn valid_read_description(text string) bool {
	return text.len <= 4096 && text.trim_space() != '' && utf8.validate_str(text)
		&& !text.bytes().any(it == 127 || (it < 32 && it !in [`\t`, `\n`, `\r`]))
}

// The worker receives only the explicitly approved saved declarations
// and those returned by a search in this prompt.
struct DiscoveryCatalog {
	tools []toolsearch.Tool
	hash  string
}

fn (h Harness) discovery_catalog(actor string) DiscoveryCatalog {
	// Exclude unavailable and sensitive declarations before computing the
	// digest and document frequencies, even for a master with broad grants.
	tools := h.deferred_catalog(actor, {}).filter(it.name != 'tool_search'
		&& h.can_offer_read(actor, it.name))
	if tools.len !in 1 .. 32 { return DiscoveryCatalog{} }
	return DiscoveryCatalog{
		tools: tools
		hash:  digest(json2.Any({
			'product': json2.Any(h.broker.product_id)
			'policy':  h.broker.pin
			'actor':   actor
			'tools':   tools.map(declaration(it))
		}))
	}
}

// Filter the actor's branch selection through the same catalog used
// for discovery. Dormant, non-catalog and reserved names stay private.
fn (catalog DiscoveryCatalog) saved_selection(tools []json2.Any) toolsearch.Selection {
	names := tools.map(str_field(it.as_map(), 'name'))
	saved := toolsearch.Selection{ add: names }
	return toolsearch.Selection{ add: saved.offered(catalog.tools).map(it.name) }
}

// Pin the exact order as well as the authorized catalog. A search-only
// approval cannot be reused to expose a saved tool on the first request.
fn (catalog DiscoveryCatalog) scope(initial toolsearch.Selection) string {
	if initial.add.len == 0 || catalog.hash == '' { return catalog.hash }
	return digest(json2.Any({
		'catalog': json2.Any(catalog.hash)
		'initial': strings_any(initial.add)
	}))
}

fn (catalog DiscoveryCatalog) review(tools []json2.Any) json2.Any {
	mut review := {
		'names':  json2.Any(strings_any(catalog.tools.map(it.name)))
		'digest': catalog.hash
	}
	initial := catalog.saved_selection(tools)
	if initial.add.len > 0 {
		review['withSaved'] = json2.Any({
			'names':  json2.Any(strings_any(initial.add))
			'digest': catalog.scope(initial)
		})
	}
	return review
}

fn search_declaration() json2.Any {
	return json2.Any({
		'name':        json2.Any('tool_search')
		'description': 'Find approved catalog tools for this prompt. Use a returned tool on a later call.'
		'inputSchema': json2.Any({
			'type':                 json2.Any('object')
			'additionalProperties': false
			'required':             strings_any(['query'])
			'properties':           json2.Any({
				'query': json2.Any({
					'type':      json2.Any('string')
					'minLength': 1
					'maxLength': 500
				})
				'limit': json2.Any({
					'type':    json2.Any('integer')
					'minimum': 1
					'maximum': 8
				})
			})
		})
	})
}

fn (catalog DiscoveryCatalog) search(selection toolsearch.Selection, args map[string]json2.Any) !(toolsearch.Selection, string) {
	limit := model.discovery_arguments(args)!
	result := toolsearch.search(selection.remaining(catalog.tools), str_field(args, 'query'), limit)!.as_map()
	names := string_list(field(result, 'details').as_map(), 'loaded')
	output := field(result, 'output').as_array()[0] or { return error('Missing catalog search result') }
	return selection.load(names), str_field(output.as_map(), 'text')
}

fn (catalog DiscoveryCatalog) declarations(selection toolsearch.Selection) []json2.Any {
	mut tools := [search_declaration()]
	for tool in selection.offered(catalog.tools) { tools << declaration(tool) }
	return tools
}

// Rebuild the offer from host searches. A call cannot use a later match,
// a forged tool result, or an alias added by another user or prompt.
fn (catalog DiscoveryCatalog) selection(packet map[string]json2.Any) !toolsearch.Selection {
	// Only discovery packets have the mandatory search declaration.
	if catalog.hash == '' || 'toolSearchDigest' !in packet {
		return error('Missing tool discovery scope')
	}
	limit := model.tool_call_limit(packet, 4)!
	model.read_result_ids(packet, limit)!
	saved := model.initial_tool_count(packet)!
	offers := field(packet, 'modelTools').as_array()
	mut selected := toolsearch.Selection{
		add: offers[1..1 + saved].map(str_field(it.as_map(), 'name'))
	}
	if str_field(packet, 'toolSearchDigest') != catalog.scope(selected) {
		return error('Changed tool discovery scope')
	}
	if 'toolResults' in packet {
		for value in field(packet, 'toolResults').as_array() {
			row := value.as_map()
			name := str_field(row, 'name')
			if name == 'tool_search' {
				expanded, text := catalog.search(selected, read_arguments(row)!)!
				if text != str_field(row, 'output') { return error('Changed tool search result') }
				selected = expanded
			} else if name !in selected.add {
				return error('Tool used before discovery')
			}
		}
	}
	if digest(field(packet, 'modelTools')) != digest(catalog.declarations(selected)) {
		return error('Changed catalog offers')
	}
	return selected
}

// Search output is plain, untrusted text. The control object never
// crosses the worker boundary. Saving requires a separate host checkpoint.
fn (call CatalogCall) expand_discovery(packet map[string]json2.Any) !(map[string]json2.Any, string) {
	next, text := call.catalog.search(call.selection, call.args)!
	mut expanded := map[string]json2.Any{}
	for k, value in packet { expanded[k] = value }
	expanded['modelTools'] = call.catalog.declarations(next)
	return expanded, text
}
