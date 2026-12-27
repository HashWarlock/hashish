module main

import json2
import sdk.extension

// One function per assistant turn. Identity must be available in the
// first chunk and cannot be redirected by subsequent argument fragments.
fn (mut s CompletionStream) tool_delta(value []json2.Any) ! {
	if s.turn.limit == 0 || value.len != 1 || value[0] !is map[string]json2.Any
		|| s.content != '' || s.private_delta {
		return error('Unexpected streamed tool')
	}
	item := value[0].as_map()
	if item.keys().any(it !in ['index', 'id', 'type', 'function'])
		|| json2.encode(item['index']!) != '0' || item['function']! !is map[string]json2.Any {
		return error('Invalid tool fragment')
	}
	f := item['function']!.as_map()
	if f.keys().any(it !in ['name', 'arguments']) || f['arguments']! !is string {
		return error('Invalid tool arguments')
	}
	if s.call_id == '' {
		if item['type']! != json2.Any('function') || item['id']! !is string || f['name']! !is string {
			return error('Missing function identity')
		}
		id := item['id']!.str()
		name := f['name']!.str()
		if id == '' || !s.turn.allows(id, name) { return error('Tool not offered') }
		s.call_id = id
		s.call_name = name
	} else if ('id' in item && item['id']! != json2.Any(s.call_id))
		|| ('type' in item && item['type']! != json2.Any('function'))
		|| ('name' in f && f['name']! != json2.Any(s.call_name)) {
		return error('Changed tool identity')
	}
	piece := f['arguments']!.str()
	if piece == '' { return }
	if s.deltas >= 300 || s.arguments.len + piece.len > 4096 {
		return error('Tool stream exceeds limits')
	}
	s.forward_tool(provider, s.selected, extension.ToolDelta{s.call_id, s.call_name, s.deltas, piece})!
	s.arguments += piece
	s.deltas++
}
