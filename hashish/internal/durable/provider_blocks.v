module durable

// Normalized, private AssistantMessageEvent blocks from the pinned Pi
// stream protocol. See docs/vroom/PI-LICENSE. No transport runs here.
import hashish.internal.contracts
import hashish.internal.model { argument_snapshot, encode, field, json_member_count, str_field }
import hashish.internal.security { outcome_matches }
import json2

const stream_invalid = 'Provider stream unavailable'

struct ProviderBlock {
	kind     string
	redacted bool
	id       string
	name     string
mut:
	ended bool
	text  string
	args  map[string]json2.Any
}

fn (block ProviderBlock) value() json2.Any {
	if block.kind == 'toolcall' {
		return tail_snapshot({
			'type':      json2.Any('toolCall')
			'id':        block.id
			'name':      block.name
			'arguments': block.args
		})
	}
	mut row := {
		'type': json2.Any(block.kind)
	}
	row[block.kind] = block.text
	if block.redacted { row['redacted'] = true }
	return row
}

fn (mut p ProviderState) start_block(kind string, row map[string]json2.Any) ! {
	base := ['sequence', 'type', 'contentIndex']
	mut block := ProviderBlock{ kind: kind }
	match kind {
		'text' { query_keys(row, base)! }
		'thinking' {
			query_keys(row, ['sequence', 'type', 'contentIndex', 'redacted'])!
			if 'redacted' in row && field(row, 'redacted') !is bool { return error(stream_invalid) }
			block = ProviderBlock{ kind: kind, redacted: field(row, 'redacted').bool() }
		}
		'toolcall' {
			query_keys(row, ['sequence', 'type', 'contentIndex', 'id', 'name'])!
			id := str_field(row, 'id')
			name := str_field(row, 'name')
			if !task_label(name) || !task_label(id) || p.blocks.any(it.id == id)
				|| p.blocks.filter(it.kind == 'toolcall').len >= 8 {
				return error(stream_invalid)
			}
			block = ProviderBlock{ kind: kind, id: id, name: name }
		}
		else { return error(stream_invalid) }
	}
	p.blocks << block
}

fn (mut block ProviderBlock) finish_tool(row map[string]json2.Any) ! {
	query_keys(row, ['sequence', 'type', 'contentIndex', 'toolCall'])!
	if block.text.len == 0 {
		// A complete call may arrive without any deltas.
		call := query_object(row, 'toolCall')!
		block.args = tail_snapshot(query_object(call, 'arguments')!).as_map()
		if encode(block.args).len > 4096 { return error(stream_invalid) }
	} else {
		_, complete := argument_snapshot(block.text)!
		if !complete || jsonl_members(block.text, true)! != json_member_count(encode(block.args), false) {
			return error(stream_invalid)
		}
	}
	store_same(block.value(), field(row, 'toolCall'))!
	block.ended = true
}

fn (mut p ProviderState) update(event string, row map[string]json2.Any) ! {
	kind, action := event.split_once('_') or { return error(stream_invalid) }
	if action !in ['start', 'end', 'delta'] { return error(stream_invalid) }
	i := query_id(row, 'contentIndex')!
	if i < 0 || i >= 32 { return error(stream_invalid) }
	index := int(i)
	exists := index < p.blocks.len
	end := action == 'end'
	if !contracts.provider_boundary(index, p.blocks.len, action == 'start', end,
		exists && p.blocks[index].kind == kind, exists && p.blocks[index].ended,
		exists && p.blocks[index].redacted) {
		return error(stream_invalid)
	}
	if action == 'start' {
		p.start_block(kind, row)!
		return
	}
	mut block := &p.blocks[index]
	if kind == 'toolcall' && end {
		before := block.text.len
		block.finish_tool(row)!
		p.bytes = contracts.provider_bytes(p.bytes, before, encode(block.args).len)
		if p.bytes < 0 { return error(stream_invalid) }
		return
	}
	key := if end { 'content' } else { 'delta' }
	query_keys(row, ['sequence', 'type', 'contentIndex', key])!
	part := field(row, key)
	if part !is string || (block.redacted && part.str() != '') { return error(stream_invalid) }
	text := if end { part.str() } else { block.text + part.str() }
	p.bytes = contracts.provider_bytes(p.bytes, block.text.len, text.len)
	if p.bytes < 0 || !safe_text(text, 16384, true) { return error(stream_invalid) }
	if kind == 'toolcall' && text.len > 0 {
		args, _ := argument_snapshot(text)!
		if !outcome_matches('noCredentials', json2.Any(json2.null), args) {
			return error(stream_invalid)
		}
		block.args = args
	}
	block.text = text
	block.ended = end
}
