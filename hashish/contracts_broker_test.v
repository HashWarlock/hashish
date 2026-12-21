module hashish

import hashish.internal.contracts
import json2
import os
import rand

fn test_broker_denials_override_master_and_worker_grants() ! {
	steps := ['catalog.compare', 'context.build']
	base := Broker{
		master: 'master'
		agents: {
			'master': []string{}
			'worker': ['brief']
			'other':  []string{}
		}
		skills: {
			'brief': Skill{ steps: steps }
		}
	}
	for actor in ['master', 'worker'] {
		assert base.authorize(actor, 'brief')!.steps == steps
		for blocked in [steps[..1], steps[1..], steps] {
			mut denied := map[string]string{}
			for tool in blocked {
				denied[tool] = 'control'
			}
			broker := Broker{ ...base, denied: denied }
			broker.authorize(actor, 'brief') or {
				assert err.msg() == '${blocked[0]} denied by control'
				assert field(broker.contract(actor).as_map(), 'tools').as_array().len == 0
				continue
			}
			assert false, 'A denied tool was available to ${actor}'
		}
	}
	for actor in ['other', 'unknown'] {
		for name in ['brief', 'unregistered'] {
			base.authorize(actor, name) or {
				assert err.msg() == 'Skill not granted to this agent'
				continue
			}
			assert false
		}
	}
	for invalid in [[]string{}, ['a', 'b', 'c']] {
		broken := Broker{
			...base
			skills: {
				'brief': Skill{ steps: invalid }
			}
		}
		if _ := broken.authorize('master', 'brief') {
			assert false
		}
	}
}

fn test_broker_tool_chain_and_backend_matrix() {
	assert !supported_steps([])
	assert !supported_steps(['catalog.review', 'context.get', 'context.build'])
	for first in harness_tools {
		assert supported_steps([first]) == (first != 'catalog.publish')
		for second in harness_tools {
			expected := match first {
				'catalog.review' {
					second in ['context.build', 'context.query', 'context.get', 'catalog.publish']
				}
				'catalog.compare' { second in ['context.build', 'context.query', 'context.get'] }
				else { false }
			}
			assert supported_steps([first, second]) == expected
		}
		for backend in ['', 'mongodb', 'neo4j', 'unsupported'] {
			for drivers in [true, false] {
				valid := if first == 'catalog.review' {
					drivers && backend in ['mongodb', 'neo4j']
				} else {
					backend == ''
				}
				assert contracts.skill_backend_allowed(first, backend, drivers) == valid
			}
		}
	}
}

fn test_broker_omitted_optional_maps() ! {
	root := os.join_path(@VMODROOT, 'examples', 'dispatch')
	mut policy := read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json'))!
	policy.delete('workflows')
	policy.delete('securityPacks')
	policy.delete('principals')
	path := os.join_path(os.temp_dir(), 'broker-' + rand.uuid_v4() + '.json')
	write_new(path, pretty(policy))!
	defer { os.rm(path) or {} }
	h := load_harness(root, path)!
	assert h.plans.len == 0 && h.broker.packs.len == 0
	if _ := h.grants('sha256:' + 'a'.repeat(64), 'orchestrator') {
		assert false
	}
}

fn test_broker_workflow_only_needs_a_workflow_and_sole_master() ! {
	catalog := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	mut policy := read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json'))!
	user := 'sha256:' + 'a'.repeat(64)
	for agents in [['guard'], ['analyst'], ['orchestrator', 'analyst'], ['orchestrator']] {
		policy['principals'] = json2.Any({
			user: json2.Any({
				'agents':       json2.Any(strings_any(agents))
				'audit':        json2.Any(false)
				'workflowOnly': json2.Any(agents != ['guard'])
			})
		})
		if agents == ['orchestrator'] {
			new_broker(catalog, policy)!
		} else if _ := new_broker(catalog, policy) {
			assert false, 'Unexpected assignment ${agents}'
		}
	}
	policy.delete('workflows')
	if _ := new_broker(catalog, policy) {
		assert false, 'Packs alone cannot supply a registered workflow'
	}
	policy.delete('securityPacks')
	for omitted in [true, false] {
		if !omitted {
			policy['workflows'] = map[string]json2.Any{}
		}
		new_broker(catalog, policy) or {
			assert err.msg().contains('Workflow-only access')
			continue
		}
		assert false
	}
}
