module workflow

import hashish.internal.broker { Broker, Skill }
import hashish.internal.model { parse_json }
import json2

const switch_spec = '{
 "description":"Conditional lookup",
 "edges":[
  {"id":"first","from":"request","to":"fast","when":{"field":"priority","op":"atLeast","value":4},"message":{"id":"request.query"}},
  {"id":"second","from":"request","to":"normal","default":true,"message":{"id":"request.query"}}
 ],
 "nodes":[
  {"id":"request","kind":"input","needs":[],"outcome":"valid","fields":{"query":"string","priority":"integer"}},
  {"id":"brief","kind":"context","needs":["request"],"outcome":"context","agent":"staff","skill":"build","args":{"query":"request.query"}},
  {"id":"guard","kind":"security","needs":["brief"],"outcome":"access","agent":"guard","minEvidence":1,"requireClean":true},
  {"id":"fast","kind":"agent","needs":["guard","request"],"outcome":"quick","agent":"staff","skill":"fetch","args":{"id":"request.query"}},
  {"id":"normal","kind":"agent","needs":["request","guard"],"outcome":"regular","agent":"staff","skill":"fetch","args":{"id":"request.query"}},
  {"id":"result","kind":"output","needs":["normal","fast"],"outcome":"release","fields":{"body":{"paths":["fast.chunk","normal.chunk"],"type":"string"}}},
  {"id":"end","kind":"exit","needs":["result"],"outcome":"done","criteria":[{"field":"body","op":"nonempty"}]}
 ]
}'

fn compile_switch(spec string) !Plan {
	b := Broker{
		master:         'master'
		security_agent: 'guard'
		agents:         {
			'staff': ['fetch', 'build']
			'guard': []string{}
		}
		skills:         {
			'fetch': Skill{ steps: ['context.get'] }
			'build': Skill{ steps: ['context.build'] }
		}
	}
	return workflow_plan(b, 'test', parse_json(spec)!)!
}

fn test_reject_unreviewable_edges_and_ambiguous_joins() ! {
	assert compile_switch(switch_spec)!.routes.active == 6
	for pair in [
		['"edges":[', '"edges":null,"other":['],
		['"id":"first"', '"id":"first","extra":false'],
		['"id":"first"', '"id":"second"'],
		['"id":"first"', '"id":"Upper"'],
		['"from":"request"', '"from":"brief"'],
		['"to":"normal"', '"to":"fast"'],
		['"to":"normal"', '"to":"guard"'],
		['"to":"normal"', '"to":"unknown"'],
		['"needs":["guard","request"]', '"needs":["guard"]'],
		['"needs":["request","guard"]', '"needs":["request","fast"]'],
		['"needs":["request","guard"]', '"needs":["request"]'],
		['"needs":["normal","fast"]', '"needs":["fast"]'],
		['"default":true', '"default":false'],
		['"default":true', '"default":"true"'],
		['"default":true,', ''],
		['"default":true', '"when":false'],
		['"when":', '"default":true,"when":'],
		['"when":{"field":"priority","op":"atLeast","value":4}', '"default":true'],
		['"op":"atLeast"', '"op":"eval"'],
		['"field":"priority"', '"field":"missing"'],
		['"field":"priority"', '"field":"query"'],
		['"value":4', '"value":"4"'],
		['"value":4', '"value":9007199254740992'],
		['"value":4', '"value":4,"expression":"true"'],
		['"message":{"id":"request.query"}', '"message":{}'],
		['"message":{"id":"request.query"}', '"message":{"id":"request.query","role":"guard"}'],
		['"message":{"id":"request.query"}', '"message":{"id":"request.other"}'],
		['"id":"request.query"', '"id":"request.priority"'],
		['"id":"request.query"', '"id":"brief.evidence.0.hash"'],
		['"paths":["fast.chunk","normal.chunk"]', '"path":"fast.chunk"'],
		['"paths":["fast.chunk","normal.chunk"]', '"paths":["fast.chunk"]'],
		['"paths":["fast.chunk","normal.chunk"]', '"paths":false'],
		['"normal.chunk"', '"fast.id"'],
		['"normal.chunk"', '"request.query"'],
		['"normal.chunk"', '42'],
	] {
		spec := switch_spec.replace(pair[0], pair[1])
		assert spec != switch_spec
		if _ := compile_switch(spec) {
			assert false, 'Accepted invalid switch: ${pair}'
		}
	}
}

fn test_single_edge_requires_delivery_and_does_not_skip_other_workers() ! {
	one := switch_spec.all_before('"edges":') +
		'"edges":[{"id":"only","from":"request","to":"fast","message":{"id":"request.query"}}],"nodes":' +
		switch_spec.all_after('"nodes":').replace('"paths":["fast.chunk","normal.chunk"]', '"path":"fast.chunk"')
	table := compile_switch(one)!.routes
	assert table.active == 7
	mut run := table.start()
	edge := run.record('request', parse_json('{"query":"x","priority":2}')!)!
	assert edge.id == 'only'
	assert !run.skipped('normal')
	assert !run.ready('fast', ['request', 'guard'], false)
	if _ := run.record('fast', json2.Any(true)) {
		assert false, 'Undelivered worker completed'
	}
	assert !run.complete()
}

fn test_switch_execution_cannot_forge_completion_or_retry() ! {
	// Both predicates match priority 5. Declaration order wins.
	spec := switch_spec.replace('"default":true', '"when":{"field":"priority","op":"atLeast","value":0}')
	table := compile_switch(spec)!.routes
	for priority in [5, 2] {
		mut run := table.start()
		target := if priority == 5 { 'fast' } else { 'normal' }
		other := if priority == 5 { 'normal' } else { 'fast' }
		edge := run.record('request', json2.Any({
			'priority': json2.Any(priority)
			'query':    'x'
		}))!
		assert edge.target == target
		assert run.skipped(other)
		assert !run.ready(other, ['request'], false)
		assert !run.ready('result', [target, other], true)
		for id in ['brief', 'guard'] {
			run.record(id, json2.Any(true))!
		}
		assert run.ready(target, ['request', 'guard'], false)
		for bad in [[other, 'staff', 'fetch'], [target, 'master', 'fetch'], [target, 'staff', 'build']] {
			if _ := run.accept(edge, bad[0], bad[1], bad[2]) {
				assert false
			}
		}
		run.accept(edge, target, 'staff', 'fetch')!
		if _ := run.accept(edge, target, 'staff', 'fetch') {
			assert false, 'Repeated delivery'
		}
		run.record(target, json2.Any(true))!
		assert !run.ready('result', [target, other], false)
		assert run.ready('result', [target, other], true)
		run.record('result', json2.Any(true))!
		assert !run.complete()
		run.record('end', json2.Any(true))!
		assert run.complete()
	}
}

fn test_invalid_predicate_input_cannot_reach_default() ! {
	table := compile_switch(switch_spec)!.routes
	for raw in ['{}', 'null', '{"priority":"5"}', '{"priority":2.5}', '{"priority":9007199254740992}'] {
		mut run := table.start()
		if _ := run.record('request', parse_json(raw)!) {
			assert false, raw
		}
		assert !run.complete()
	}
}

fn test_projection_needs_one_active_result_and_the_declared_member() ! {
	spec := parse_json('{"paths":["fast.chunk","normal.chunk"],"type":"string"}')!.as_map()
	for raw in ['{}', '{"fast":{}}', '{"fast":{},"normal":{"chunk":"wrong"}}'] {
		if _ := output_value(parse_json(raw)!.as_map(), spec) {
			assert false, raw
		}
	}
	assert output_value(parse_json('{"normal":{"chunk":"ok"}}')!.as_map(), spec)!.str() == 'ok'
}
