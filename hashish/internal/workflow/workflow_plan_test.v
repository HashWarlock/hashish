module workflow

import hashish.internal.broker { Broker, Skill }
import hashish.internal.model { parse_json, str_field }
const plan_definition = '{
  "description":"Fetch evidence",
  "nodes":[
    {"id":"end","kind":"exit","outcome":"example","needs":["report"],"criteria":[
      {"op":"nonempty","field":"body"},
      {"op":"atLeast","field":"size","value":1},
      {"op":"equals","field":"source","value":"catalog"}
    ]},
    {"id":"report","kind":"output","outcome":"example","needs":["read","lookup"],"fields":{
      "body":{"path":"read.chunk","type":"string"},
      "source":{"path":"lookup.0.kind","type":"string"},
      "size":{"path":"read.totalBytes","type":"integer"}
    }},
    {"id":"read","kind":"agent","outcome":"example","needs":["check"],"agent":"staff","skill":"fetch","args":{"id":"brief.evidence.0.hash"}},
    {"id":"lookup","kind":"agent","outcome":"example","needs":["check"],"agent":"staff","skill":"find","args":{"query":"request.query"}},
    {"id":"check","kind":"security","outcome":"example","needs":["brief"],"agent":"guard","minEvidence":1,"requireClean":true},
    {"id":"brief","kind":"context","outcome":"example","needs":["request"],"agent":"staff","skill":"build","args":{"query":"request.query"}},
    {"id":"request","kind":"input","outcome":"example","needs":[],"fields":{"query":"string"}}
  ]
}'

fn plan_broker() Broker {
	return Broker{
		master:         'master'
		security_agent: 'guard'
		agents:         {
			'master': []string{}
			'staff':  ['fetch', 'find', 'build', 'write']
			'guard':  []string{}
		}
		skills:         {
			'fetch': Skill{ steps: ['context.get'] }
			'find':  Skill{ steps: ['context.query'] }
			'build': Skill{ steps: ['context.build'] }
			'write': Skill{ steps: ['case.close'] }
		}
	}
}

fn test_workflow_plan_dag_order_and_join() ! {
	b := plan_broker()
	plan := workflow_plan(b, 'fetch_evidence', parse_json(plan_definition)!)!
	assert plan.nodes.map(str_field(it, 'id')) == ['request', 'brief', 'check', 'lookup', 'read', 'report',
		'end']
	chain := plan_definition.replace('"needs":["read","lookup"]', '"needs":["read"]')
		.replace('"needs":["check"],"agent":"staff","skill":"fetch"', '"needs":["lookup"],"agent":"staff","skill":"fetch"')
		.replace('brief.evidence.0.hash', 'lookup.0.hash')
	assert workflow_plan(b, 'chain', parse_json(chain)!)!.nodes.len == 7
}

fn test_workflow_plan_rejects_invalid_definitions_at_review() ! {
	b := plan_broker()
	for name in ['', 'Upper', 'a.b', 'a'.repeat(49)] {
		if _ := workflow_plan(b, name, parse_json(plan_definition)!) {
			assert false, name
		}
	}
	for mutation in [
		['"nodes":', '"unknown":1,"nodes":'],
		['"description":"Fetch evidence"', '"description":" "'],
		['"id":"read"', '"id":"lookup"'],
		['"id":"end"', '"id":"x.y"'],
		['"kind":"security"', '"kind":"opaque"'],
		['"needs":["request"]', '"needs":["absent"]'],
		['"needs":["brief"]', '"needs":["request"]'],
		['"needs":["check"]', '"needs":["brief"]'],
		['"needs":["check"]', '"needs":["report"]'],
		['"needs":["read","lookup"]', '"needs":["lookup"]'],
		['"needs":["report"]', '"needs":["report","report"]'],
		['"needs":["report"]', '"needs":"report"'],
		['"needs":[]', '"needs":["end"]'],
		['"agent":"guard"', '"agent":"staff"'],
		['"agent":"staff"', '"agent":"master"'],
		['"agent":"staff"', '"agent":"absent"'],
		['"skill":"build"', '"skill":"find"'],
		['"skill":"fetch"', '"skill":"write"'],
		['"skill":"fetch"', '"skill":"unknown"'],
		['"minEvidence":1', '"minEvidence":51'],
		['"requireClean":true', '"requireClean":"true"'],
		['"query":"string"', '"query":"anything"'],
		['"query":"string"', '"query":"integer"'],
		['"query":"request.query"', '"query":"request.invalid"'],
		['"query":"request.query"', '"query":3'],
		['"query":"request.query"', '"query":"request.query","extra":"request.query"'],
		['"query":"request.query"', ''],
		['"brief.evidence.0.hash"', '"lookup.0.hash"'],
		['"brief.evidence.0.hash"', '"brief..hash"'],
		['"brief.evidence.0.hash"', '"brief.evidence.-1.hash"'],
		['"path":"read.chunk"', '"path":"end"'],
		['"type":"integer"', '"type":"uuid"'],
		['"op":"atLeast"', '"op":"all"'],
		['"field":"body"', '"field":"missing"'],
		['"op":"nonempty"', '"op":"equals"'],
		['"value":1', '"value":"1"'],
		['"value":"catalog"', '"value":false'],
	] {
		changed := plan_definition.replace(mutation[0], mutation[1])
		assert changed != plan_definition
		if _ := workflow_plan(b, 'demo', parse_json(changed)!) {
			assert false, 'Invalid workflow accepted: ${mutation}'
		}
	}
}

fn test_workflow_plan_rejects_worker_without_grant_and_privileged_guard() ! {
	b := plan_broker()
	for grants in [
		{
			'staff': ['build', 'find']
			'guard': []string{}
		},
		{
			'staff': ['build', 'fetch', 'find']
			'guard': ['read']
		},
		{
			'staff': ['build', 'fetch', 'find']
		},
	] {
		candidate := Broker{ ...b, agents: grants }
		if _ := workflow_plan(candidate, 'demo', parse_json(plan_definition)!) {
			assert false
		}
	}
}

// Every malformed policy is a validation failure, even when a node, binding
// or criterion has a JSON type for which a map or list is unavailable.
fn test_workflow_plan_rejects_wrong_json_shapes() ! {
	b := plan_broker()
	for invalid in ['null', 'false', '2', '""', '[]', '{}'] {
		if _ := workflow_plan(b, 'invalid', parse_json(invalid)!) {
			assert false, invalid
		}
		for original in [
			'"Fetch evidence"',
			'"end"',
			'"staff"',
			'"request.query"',
			'"atLeast"',
			'{"op":"nonempty","field":"body"}',
			'{"path":"read.chunk","type":"string"}',
			'{"query":"request.query"}',
			'{"query":"string"}',
			'{"id":"request","kind":"input","outcome":"example","needs":[],"fields":{"query":"string"}}',
		] {
			changed := plan_definition.replace(original, invalid)
			assert changed != plan_definition
			if _ := workflow_plan(b, 'invalid', parse_json(changed)!) {
				assert false, 'Accepted ${invalid} in place of ${original}'
			}
		}
	}
}

fn test_raw_map_discussion_is_not_a_workflow_source() ! {
	b := plan_broker()
	mut skills := b.skills.clone()
	skills['find'] = Skill{ steps: ['map.view'] }
	if _ := workflow_plan(Broker{ ...b, skills: skills }, 'fetch_evidence', parse_json(plan_definition)!) {
		assert false, 'Raw discussion must stay out of delegated workflow results'
	} else {
		assert err.msg().contains('Raw map discussion')
	}
}
