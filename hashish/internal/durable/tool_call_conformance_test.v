module durable

import hashish.internal.broker { Skill }
import hashish.internal.contracts
import json2

struct ModelReadFixtures {
	revision      string
	restart_limit int
	schemas       []ModelReadSchema
	calls         []ModelReadAdmission
	recoveries    []ModelReadRecovery
	coercions     []ModelReadCoercion
}

struct ModelReadSchema {
	step       string
	name       string
	parameters json2.Any = json2.null
}

struct ModelReadAdmission {
	step      string
	requested string
	candidate string
	offered   bool
	policy    string
	args      map[string]json2.Any
	restarts  int
	decision  string
	saved     string
}

struct ModelReadRecovery {
	admission int
	candidate string
	current   string
	restarts  int
	lost      bool
	decision  string
}

struct ModelReadCoercion {
	step       string
	args       map[string]json2.Any
	normalized map[string]json2.Any
}

// Pi uses a configurable restart threshold. The fixture sets it to the
// Vroom lease limit, with an expired lease for every interrupted attempt.
fn model_read_claim(restarts int) !int {
	mut task := {
		'status':     json2.Any(if restarts == 0 { 'pending' } else { 'running' })
		'attempt':    restarts
		'leaseUntil': if restarts == 0 { 0 } else { 10 }
	}
	if restarts > 0 { task['lease'] = '00000000-0000-4000-8000-000000000001' }
	return claim_decision(task, true, 10)!
}

fn test_pinned_model_call_admission_and_replay() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-tool-call.json').to_string()
	f := json2.decode[ModelReadFixtures](raw, strict: true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.restart_limit == 3
	assert f.schemas.len == 3
	mut skills := map[string]Skill{}
	for item in f.schemas {
		assert contracts.model_read_allowed(item.step, true, true, true)
		skill := Skill{ steps: [item.step] }
		assert json2.encode(json2.Any(skill.input_schema())) == json2.encode(item.parameters)
		skills[item.step] = skill
	}
	assert f.calls.len == 85
	mut accepted := 0
	for i, item in f.calls {
		label := 'admission ${i} (${item.requested})'
		claim := model_read_claim(item.restarts)!
		if claim == 2 {
			assert item.decision == 'restart_limit', label
			continue
		}
		assert claim == 1, label
		if !contracts.offered_tool(item.requested == item.candidate, item.offered) {
			assert item.decision == 'tool_unavailable', label
			continue
		}
		skills[item.step]!.validate_args(item.args) or {
			assert item.decision == 'invalid_arguments', label
			continue
		}
		assert item.decision == 'execute', label
		// An absent registration policy becomes unsafe at intent. This
		// comparison stops before execution, including Pi's unsafe cases.
		assert item.saved in ['safe', 'unsafe']
		assert contracts.tool_replay_allowed(item.saved, 'safe', true) == (item.policy == 'safe')
		accepted++
	}
	assert accepted == 32
	assert f.recoveries.len == 360
	mut reruns := 0
	mut lost := 0
	for i, item in f.recoveries {
		original := f.calls[item.admission]
		assert original.decision == 'execute' && original.saved != ''
		label := 'recovery ${i} (${original.requested})'
		claim := model_read_claim(item.restarts)!
		if claim == 2 {
			assert item.decision == 'restart_limit', label
			continue
		}
		assert claim == 1, label
		// A lost presentation slot never replaces the durable intent or
		// changes the exact-name and dual-policy recovery decision.
		visible := contracts.offered_tool(original.requested == item.candidate, original.offered)
		if contracts.tool_replay_allowed(original.saved, item.current, visible) {
			assert item.decision == 'execute', label
			reruns++
			if item.lost { lost++ }
		} else {
			assert item.decision == 'interrupted', label
		}
	}
	assert reruns == 12 && lost == 6
	// Keep coercion outside the exact matches. Pi repairs these arguments
	// before committing intent. The broker requires the right type up front.
	assert f.coercions.len == 9
	for item in f.coercions {
		skill := skills[item.step]!
		if _ := skill.validate_args(item.args) {
			assert false
		}
		skill.validate_args(item.normalized)!
	}
}

fn test_model_read_scope_stays_narrower_than_tool_discovery() {
	for mask in 0 .. 8 {
		authorized := (mask & 1) != 0
		single := (mask & 2) != 0
		native := (mask & 4) != 0
		for step in ['context.get', 'context.query', 'context.build'] {
			assert contracts.model_read_allowed(step, authorized, single, native) == (mask == 7)
		}
		for step in ['context', 'context.write', 'context.get.more', 'case.get', 'map.view',
			'catalog.compare', 'vroom.read', 'vroom.generate', 'ext.read', 'workflow.read', ''] {
			assert !contracts.model_read_allowed(step, authorized, single, native)
		}
	}
	for policy in ['', 'Safe', 'safe ', 'unsafe', 'unknown'] {
		assert !contracts.tool_replay_allowed(policy, 'safe', true)
		assert !contracts.tool_replay_allowed('safe', policy, true)
	}
	assert !contracts.tool_replay_allowed('safe', 'safe', false)
}
