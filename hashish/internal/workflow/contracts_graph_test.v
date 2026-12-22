module workflow

import hashish.internal.broker { Broker, Skill }
import hashish.internal.model { parse_json, str_field }
// Put the gates out of order. At 27 workers the last worker owns bit 31.
fn graph_fixture(count int, joined int) string {
	mut reads := []string{}
	mut needs := []string{}
	for i in 0 .. count {
		reads << '{"id":"worker${i}","kind":"agent","outcome":"record","needs":["guard"],
			"agent":"reader","skill":"fetch","args":{"id":"brief.evidence.0.id"}}'
		if i < joined {
			needs << '"worker${i}"'
		}
	}
	return '{"description":"Parallel review","nodes":[
		{"id":"end","kind":"exit","outcome":"done","needs":["report"],
			"criteria":[{"field":"body","op":"nonempty"}]},
		{"id":"report","kind":"output","outcome":"release","needs":[${needs.join(',')}],
			"fields":{"body":{"path":"worker0.chunk","type":"string"}}},
		{"id":"guard","kind":"security","outcome":"access","needs":["brief"],
			"agent":"auditor","minEvidence":1,"requireClean":true},
		{"id":"request","kind":"input","outcome":"query","needs":[],"fields":{"query":"string"}},
		{"id":"brief","kind":"context","outcome":"context","needs":["request"],
			"agent":"reader","skill":"build","args":{"query":"request.query"}},
		${reads.join(',')}
	]}'
}

fn graph_fixture_order(policy string) ![]string {
	b := Broker{
		master:         'master'
		security_agent: 'auditor'
		agents:         {
			'master':  ['fetch']
			'reader':  ['build', 'fetch', 'publish', 'review']
			'auditor': []string{}
		}
		skills:         {
			'fetch':   Skill{ steps: ['context.get'] }
			'build':   Skill{ steps: ['context.build'] }
			'publish': Skill{ steps: ['catalog.review', 'catalog.publish'] }
			'review':  Skill{ steps: ['catalog.review', 'context.build'] }
		}
	}
	plan := workflow_plan(b, 'parallel', parse_json(policy)!)!
	return plan.nodes.map(str_field(it, 'id'))
}

fn test_graph_full_width_join_and_orphan() ! {
	order := graph_fixture_order(graph_fixture(27, 27))!
	assert order.len == 32
	assert order[..3] == ['request', 'brief', 'guard']
	assert order[30..] == ['report', 'end']
	for i in 0 .. 27 {
		assert 'worker${i}' in order[3..30]
	}
	graph_fixture_order(graph_fixture(27, 26)) or {
		assert err.msg() == 'Unreachable workflow worker'
		return
	}
	assert false, 'A worker in bit 31 cannot be omitted from the output join'
}

fn test_graph_rejects_width_overflow_before_assigning_bits() {
	graph_fixture_order(graph_fixture(28, 28)) or {
		assert err.msg().contains('6 to 32 nodes')
		return
	}
	assert false, 'Accepted 33 nodes'
}

fn test_graph_diamond_and_invalid_ancestry() ! {
	fork := graph_fixture(3, 3)
	// Merge workers 0 and 1 at worker 2. Both must survive the transitive join.
	diamond := fork.replace('["worker0","worker1","worker2"]', '["worker2"]')
		.replace('"worker2","kind":"agent","outcome":"record","needs":["guard"]',
			'"worker2","kind":"agent","outcome":"record","needs":["worker1","worker0"]')
	assert graph_fixture_order(diamond)! == ['request', 'brief', 'guard', 'worker0', 'worker1',
		'worker2', 'report', 'end']
	for change in [
		['["worker1","worker0"]', '["worker2","worker0"]', 'Cycle or unknown dependency'],
		['["worker1","worker0"]', '["worker1","report"]', 'Cycle or unknown dependency'],
		['["worker1","worker0"]', '["worker1","absent"]', 'Cycle or unknown dependency'],
		['["worker1","worker0"]', '["worker1","worker1"]', 'duplicate dependency'],
		['["worker1","worker0"]', '["worker1"]', 'Unreachable workflow worker'],
		['["guard"]', '["brief"]', 'Workflow bypasses security'],
		['["report"]', '["guard"]', 'Workflow bypasses output'],
		['"brief.evidence.0.id"', '"worker0.chunk"', 'Binding must reference an ancestor'],
		['"agent":"reader","skill":"fetch"', '"agent":"master","skill":"fetch"', 'worker or grant'],
		['"skill":"fetch"', '"skill":"publish"', 'must be read-only'],
		['"skill":"build"', '"skill":"review"', 'requires the context.build tool'],
	] {
		bad := diamond.replace(change[0], change[1])
		assert bad != diamond
		graph_fixture_order(bad) or {
			assert err.msg().contains(change[2]), err.msg()
			continue
		}
		assert false, 'Accepted invalid graph: ${change}'
	}
}
