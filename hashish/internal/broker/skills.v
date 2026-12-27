module broker

import hashish.internal.connectors { source_schema }
import hashish.internal.extensions
import hashish.internal.memory { lifecycle_required }
import hashish.internal.model { field, sorted_keys, str_field, strings_any }
import hashish.internal.schema { CatalogSchema }
import json2

// One contract drives discovery and validation on both transports. Catalog
// pipelines consume 'records' internally and pass only query arguments onward.
pub fn (s Skill) input_schema() map[string]json2.Any {
	if s.worker.name != '' {
		mut spec := extensions.fields_schema(s.worker.input)
		if s.worker.model_ids.len > 0 {
			mut properties := field(spec, 'properties').as_map().clone()
			properties['modelId'] = json2.Any({
				'type': json2.Any('string')
				'enum': strings_any(s.worker.model_ids)
			})
			if s.worker.thinking_levels.len > 0 {
				mut levels := []string{}
				for level in model.thinking_levels {
					if s.worker.model_ids.any(s.worker.allows_thinking(it, level)) { levels << level }
				}
				properties['thinkingLevel'] = json2.Any({
					'type': json2.Any('string')
					'enum': strings_any(levels)
				})
			}
			spec['properties'] = json2.Any(properties)
		}
		return spec
	}
	mut required := []string{}
	mut properties := map[string]json2.Any{}
	for tool in s.steps {
		match tool {
			'case.open', 'case.message', 'case.decide', 'case.get', 'case.close', 'memory.record' {
				required << lifecycle_required(tool)
			}
			'map.comment' { required << ['target', 'hash', 'message'] }
			'map.review' { required << ['id', 'verdict'] }
			'map.layout' { required << ['action', 'revision'] }
			'vroom.write' { required << ['id', 'action', 'requestId', 'revision'] }
			'vroom.context' { required << ['id', 'revision'] }
			'vroom.handoff' { required << ['id', 'revision', 'template', 'objective', 'stage', 'references'] }
			'vroom.generate' { required << ['id', 'revision', 'requestId', 'provider', 'prompt'] }
			'vroom.run' { required << ['id', 'taskId'] }
			'context.get' { required << 'id' }
			'context.build', 'context.query' { required << 'query' }
			'catalog.compare' {
				required << 'records'
				properties['records'] = json2.Any({
					'type':     json2.Any('array')
					'items':    source_schema()
					'maxItems': json2.Any(100)
				})
			}
			else {}
		}
	}
	text := json2.Any({
		'type':    json2.Any('string')
		'pattern': r'\S'
	})
	for key in required {
		if key !in properties { properties[key] = text }
	}
	last := s.steps.last()
	if last in ['case.open', 'memory.record'] {
		properties['links'] = json2.Any({
			'type':  json2.Any('array')
			'items': text
		})
	}
	if last == 'case.open' {
		for key in ['topic', 'intent', 'outcome', 'check', 'alternative'] {
			properties[key] = text
		}
	}
	if last == 'vroom.stats' {
		properties['telemetry'] = json2.Any({'type': json2.Any('boolean')})
		properties['beforeMs'] = json2.Any({
			'type': json2.Any('integer')
			'minimum': json2.Any(10000)
			'maximum': json2.Any(i64(9007199254740991))
		})
	}
	if last == 'vroom.read' {
		properties['id'] = text
		properties['exportRevision'] = integer_schema(1, 2147483647)
		properties['toolSetting'] = json2.Any({'type':json2.Any('boolean')})
		properties['providerSetting'] = json2.Any({'type':json2.Any('boolean')})
		properties['taskGraph'] = json2.Any({'type':json2.Any('boolean')})
		properties['files'] = json2.Any({'type':json2.Any('boolean')})
		properties['entries'] = json2.Any({
			'type': json2.Any('object')
			'required': strings_any(['limit'])
			'additionalProperties': false
			'properties': json2.Any({
				'limit': integer_schema(1, 100)
				'order': json2.Any({
					'type': json2.Any('string')
					'enum': strings_any(['ascending','descending'])
				})
				'minEntry': integer_schema(1, 2147483647)
				'maxEntry': integer_schema(1, 2147483647)
				'atRevision': integer_schema(1, 2147483647)
			})
		})
		properties['path'] = text
		properties['revision'] = integer_schema(1, 2147483647)
		properties['query'] = json2.Any({
			'type': json2.Any('string')
			'maxLength': 500
		})
		properties['before'] = integer_schema(1, 2147483647)
		properties['since'] = integer_schema(0, 2147483647)
		properties['limit'] = integer_schema(1, 100)
	}
	if last == 'vroom.write' || last == 'vroom.context' {
		properties['keepRecentTokens'] = integer_schema(1, 20000)
	}
	if last == 'vroom.write' {
		properties['action'] = json2.Any({
			'type': json2.Any('string')
			'enum': json2.Any(strings_any(['create', 'message', 'rename', 'pin', 'unpin',
				'archive', 'restore', 'reset', 'compact', 'draft_summary', 'cancel_summary', 'fork', 'submit', 'release', 'abort', 'put_file', 'move_file', 'remove_file',
				'edit_file', 'comment_file', 'set_provider', 'set_compaction', 'tool_search', 'clear_tools']))
		})
		properties['query'] = json2.Any({'type': json2.Any('string'), 'maxLength': 500})
		properties['limit'] = integer_schema(1, 32)
		properties['allowDraftRetry'] = json2.Any({'type': json2.Any('boolean')})
		properties['focus'] = json2.Any({'type': json2.Any('string'), 'minLength': 1, 'maxLength': 256})
		properties['profile'] = json2.Any({'type': json2.Any('string'), 'maxLength': 48})
		// Both setting actions clear a choice with explicit empty values.
		properties['provider'] = json2.Any({
			'type': json2.Any('string')
			'maxLength': 64
		})
		properties['edits'] = document_items(100, ['old', 'new'], {
			'old': json2.Any({'type': json2.Any('string'), 'minLength': 1, 'maxLength': 4096})
			'new': json2.Any({'type': json2.Any('string'), 'maxLength': 4096})
		})
		properties['comments'] = document_items(50, ['text'], {
			'start': integer_schema(0, 4095)
			'end': integer_schema(1, 4096)
			'text': json2.Any({'type': json2.Any('string'), 'pattern': r'\S', 'maxLength': 4000})
		})
		for key in ['title', 'message', 'target', 'hash', 'sourceId', 'taskId', 'path', 'content', 'destination'] { properties[key] = text }
		properties['revision'] = integer_schema(0, 2147483647)
		properties['sourceRevision'] = integer_schema(1, 2147483647)
	}
	if last == 'vroom.handoff' {
		properties['references'] = json2.Any({
			'type': json2.Any('array')
			'minItems': json2.Any(1)
			'maxItems': json2.Any(12)
			'items': text
		})
		properties['template'] = json2.Any({
			'type': json2.Any('string')
			'enum': json2.Any(strings_any(['brief', 'decision', 'review']))
		})
		properties['stage'] = json2.Any({
			'type': json2.Any('string')
			'enum': json2.Any(strings_any(['plan', 'design', 'build', 'verify', 'release', 'operate', 'respond', 'retire']))
		})
	}
	if last in ['vroom.write', 'vroom.generate', 'vroom.context'] {
		properties['modelId'] = json2.Any({
			'type': json2.Any('string')
			'minLength': 1
			'maxLength': 128
		})
		for key in ['thinkingLevel', 'runThinkingLevel'] {
			properties[key] = json2.Any({
				'type': json2.Any('string')
				'enum': strings_any(model.thinking_levels)
			})
		}
	}
	if last in ['vroom.context', 'vroom.generate'] {
		properties['includeTools'] = json2.Any({'type':json2.Any('boolean')})
		// The client may select a file already saved in this room. Content,
		// product IDs, room IDs and absolute paths are never references.
		properties['attachments'] = document_items(4, ['path', 'revision', 'digest'], {
			'path': json2.Any({'type': json2.Any('string'), 'minLength': 1, 'maxLength': 64})
			'revision': integer_schema(1, 2147483647)
			'digest': json2.Any({'type': json2.Any('string'), 'minLength': 71, 'maxLength': 71})
		})
	}
	if last == 'vroom.context' {
		properties['overflowTaskId'] = text
	}
	if last == 'vroom.generate' {
		properties['onOverflow'] = json2.Any({
			'type': json2.Any('object')
			'additionalProperties': false
			'required': strings_any(['hash', 'share'])
			'properties': json2.Any({
				'hash': json2.Any({'type': json2.Any('string'), 'minLength': 71, 'maxLength': 71})
				'share': json2.Any({'type': json2.Any('boolean')})
			})
		})
		properties['autoCompact'] = json2.Any({
			'type': json2.Any('object')
			'additionalProperties': false
			'required': strings_any(['hash', 'share'])
			'properties': json2.Any({
				'hash': json2.Any({'type': json2.Any('string'), 'minLength': 71, 'maxLength': 71})
				'share': json2.Any({'type': json2.Any('boolean')})
				'overflowTaskId': text
			})
		})
		properties['allowToolCalls'] = json2.Any({'type':json2.Any('boolean')})
		properties['retainToolResults'] = json2.Any({'type':json2.Any('boolean')})
		properties['toolCallLimit'] = integer_schema(2, 4)
		properties['allowToolSearch'] = json2.Any({'type': json2.Any('boolean')})
		properties['includeSavedTools'] = json2.Any({'type': json2.Any('boolean')})
		properties['saveToolMatches'] = json2.Any({'type': json2.Any('boolean')})
		properties['toolSearchDigest'] = json2.Any({'type': json2.Any('string'), 'minLength': 71, 'maxLength': 71})
		properties['afterTaskId'] = text
		properties['waitForRelease'] = json2.Any({'type': json2.Any('boolean')})
		properties['wakeAt'] = json2.Any({
			'type': json2.Any('integer')
			'minimum': json2.Any(1)
			'maximum': json2.Any(i64(8640000000000000))
		})
	}
	if last in ['vroom.handoff', 'vroom.generate'] {
		properties['revision'] = integer_schema(1, 2147483647)
	}
	if last == 'vroom.context' {
		properties['provider'] = text
		properties['prompt'] = text
		properties['revision'] = integer_schema(1, 2147483647)
		properties['budgetBytes'] = integer_schema(2048, 65536)
	}
	if last == 'map.view' {
		for key in ['prefix', 'stage', 'topic', 'intent', 'product', 'status', 'owner', 'outcome', 'query'] {
			properties[key] = text
		}
	}
	if last == 'map.comment' {
		properties['replyTo'] = text
		properties['id'] = text
	}
	if last == 'map.layout' {
		properties['revision'] = integer_schema(0, 2147483647)
		properties['action'] = json2.Any({
			'type': json2.Any('string')
			'enum': json2.Any(strings_any(['move', 'connect', 'disconnect']))
		})
		for key in ['id', 'from', 'to'] { properties[key] = text }
		for key in ['x', 'y'] { properties[key] = integer_schema(-100000, 100000) }
	}
	if last == 'map.review' {
		properties['verdict'] = json2.Any({
			'type': json2.Any('string')
			'enum': json2.Any(strings_any(['accept', 'reject']))
		})
	}
	if last == 'case.close' { properties['message'] = text }
	if last in ['context.query', 'context.build'] {
		properties['kind'] = text
		properties['limit'] = integer_schema(1, 50)
	}
	if last == 'context.build' {
		properties['depth'] = integer_schema(0, 3)
		properties['budgetBytes'] = integer_schema(1024, 65536)
	}
	if last == 'context.get' {
		properties['limit'] = integer_schema(4, 16384)
		properties['offset'] = integer_schema(0, 2147483647)
	}
	return {
		'type':                 json2.Any('object')
		'properties':           json2.Any(properties)
		'required':             json2.Any(strings_any(required))
		'additionalProperties': json2.Any(false)
	}
}

fn document_items(limit int, required []string, fields map[string]json2.Any) json2.Any {
	mut item := {
		'type': json2.Any('object')
		'required': strings_any(required)
		'properties': fields
		'additionalProperties': false
	}
	if 'start' in fields {
		// Draft-07 property dependencies keep both offsets together.
		item['dependencies'] = json2.Any({
			'start': json2.Any(strings_any(['end']))
			'end': strings_any(['start'])
		})
	}
	return {
		'type': json2.Any('array')
		'minItems': 1
		'maxItems': limit
		'items': item
	}
}

fn integer_schema(low int, high int) json2.Any {
	return {
		'type':    json2.Any('integer')
		'minimum': json2.Any(low)
		'maximum': json2.Any(high)
	}
}

pub fn (s Skill) validate_args(args map[string]json2.Any) ! {
	if s.worker.name == '' && s.steps.len == 0 { return error('Expected a registered skill step') }
	spec := s.input_schema()
	mut issues := []string{}
	CatalogSchema{}.verify(spec, args, 'args', mut issues)!
	if issues.len > 0 { return error(issues.join('\n')) }
	if s.worker.thinking_levels.len > 0 && !s.worker.allows_thinking(str_field(args, 'modelId'),
		str_field(args, 'thinkingLevel')) {
		return error('Thinking level unavailable for this model')
	}
	// CatalogSchema validates the closed item and field types. Its subset
	// does not include the optional pair declared by the document schema.
	if 'comments' in args && s.worker.name == '' && s.steps.last() == 'vroom.write' {
		for i, row in args['comments']!.as_array() {
			item := row.as_map()
			if ('start' in item) != ('end' in item) {
				return error('args/comments/${i} must supply both selection offsets or neither')
			}
		}
	}
}

pub fn (b Broker) contract(actor string) json2.Any {
	mut tools := []json2.Any{}
	for name in sorted_keys(b.skills.keys()) {
		s := b.authorize(actor, name) or { continue }
		tools << json2.Any({
			'name':        json2.Any(name)
			'description': s.description
			'inputSchema': json2.Any(s.input_schema())
			'annotations': json2.Any({
				'readOnlyHint':  json2.Any(s.steps.last() !in management_tools)
				'openWorldHint': json2.Any(s.backend != '' || s.worker.name != '' || s.steps.last() == 'vroom.run')
			})
		})
	}
	return {
		'tools': json2.Any(tools)
	}
}
