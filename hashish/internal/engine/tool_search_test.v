module engine

import hashish.internal.broker { Broker, Skill }
import hashish.internal.contracts
import hashish.internal.model { field, string_list }
import hashish.internal.toolsearch
import json2

fn test_search_excludes_denials_unsafe_metadata_writes_and_composites_before_ranking() ! {
	h := Harness{
		broker: Broker{
			master: 'master'
			agents: {
				'master':   []string{}
				'reviewer': ['lookup', 'secret', 'blocked', 'combo', 'write', 'timings']
			}
			denied: {
				'context.get': 'control'
			}
			skills: {
				'lookup':  Skill{ description: 'Inspect tasks', steps: ['context.query'] }
				'secret':  Skill{ description: 'Authorization: Bearer private-value', steps: ['map.view'] }
				'blocked': Skill{ description: 'Read restricted value', steps: ['context.get'] }
				'write':   Skill{ description: 'Set credentials', steps: ['vroom.write'] }
				'combo':   Skill{ description: 'Export', steps: ['catalog.compare', 'context.build'] }
				'timings': Skill{ description: 'Measure tool time', steps: ['vroom.stats'] }
				'manager': Skill{ description: 'Review deliveries', steps: ['catalog.compare'] }
			}
		}
	}
	assert h.deferred_catalog('missing', {}).len == 0
	assert h.deferred_catalog('reviewer', {}).map(it.name) == ['lookup']
	catalog := h.deferred_catalog('reviewer', {
		'vroom.stats': 'timings'
	})
	assert catalog.map(it.name) == ['lookup', 'timings']
	assert h.deferred_catalog('master', {}).map(it.name) == ['lookup', 'manager']
	empty := toolsearch.search(catalog, 'private-value deliveries restricted export credentials', 8)!
	assert string_list(field(empty.as_map(), 'details').as_map(), 'loaded').len == 0
	selected := toolsearch.Selection{ add: ['manager', 'lookup', 'timings'] }
	assert selected.offered(h.deferred_catalog('reviewer', {})).map(it.name) == ['lookup']
	assert selected.offered(catalog).map(it.name) == ['lookup', 'timings']
	assert selected.remaining(catalog).len == 0
	for flags in 0 .. 16 {
		a, b := (flags & 1) != 0, (flags & 2) != 0
		c, d := (flags & 4) != 0, (flags & 8) != 0
		assert contracts.tool_selection_access(a, b, c, d) == (flags == 15)
		assert contracts.deferred_read('context.get', a, b, c, d) == (flags == 15)
		assert !contracts.deferred_read('ext.model-fixture', a, b, c, d)
		assert !contracts.deferred_read('memory.record', a, b, c, d)
	}
}

fn test_tool_setting_requests_require_closed_types_and_bounded_limits() ! {
	write := Skill{ steps: ['vroom.write'] }
	mut request := {
		'id':        json2.Any('room')
		'action':    'tool_search'
		'requestId': 'search'
		'revision':  1
		'query':     'lookup'
	}
	write.validate_args(request)!
	for key in ['toolNames', 'actor', 'selectionDigest', 'loaded', 'inputSchema', 'control', 'addTools'] {
		request[key] = 'extra'
		if _ := write.validate_args(request) {
			assert false
		}
		request.delete(key)
	}
	for limit in [json2.Any(0), json2.Any(33), json2.Any(0.5), json2.Any('1')] {
		request['limit'] = limit
		if _ := write.validate_args(request) {
			assert false
		}
	}
}
