module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2
import os
import rand

struct ProfileTrace {
	revision string
	cases    []ProfileCase
}

struct ProfileCase {
	title string
	steps []ProfileStep
}

struct ProfileStep {
	method  string
	args    string
	at      i64
	session string
	current []string
	answer  string
	seq     i64
	blocked bool
	view    string
}

@[heap]
struct ProfileOwner {
mut:
	grant i64 = 1
}

fn (mut owner ProfileOwner) deployment(root string) !PluginDeployment {
	return plugin_deployment(root, 'payments', model.sha('owner'), fn [mut owner] () i64 {
		return owner.grant
	}, fn (_ string) !string {
		return '{"failed":[]}'
	}, '{"plugins":[],"problems":[]}')!
}

// Pi labels incarnations w1, w2. V issues a fresh number under the
// current persistent term. Only those labels differ between the views.
struct ProfileReplay {
mut:
	workers map[string]DeploymentNotice
	labels  map[string]string
	running string
}

@[heap]
struct ProfileChecks {
mut:
	index int
}

fn (mut replay ProfileReplay) observe(h PluginDeployment, step ProfileStep, args json2.Any) !WorkReply {
	id := step.session
	worker := source_text(args, 'incarnation')
	if worker !in replay.workers {
		if replay.running != '' {
			old := replay.workers[replay.running] or { return error('Missing prior worker') }
			h.stop_worker(id, old.incarnation)!
		}
		notice := h.start_worker(id)!
		replay.running = worker
		replay.workers[worker] = notice
		replay.labels[worker] = h.state.journal.term.str() + ':' + notice.incarnation.str()
	}
	held := replay.workers[worker] or { return error('Missing worker') }
	values := step.current
	mut checks := &ProfileChecks{}
	result := held.report_session_if(model.encode(source_value(args, 'report')), fn [mut checks, values, worker] () bool {
		idx := checks.index
		checks.index++
		return idx < values.len && worker == values[idx]
	})!
	if replay.running == worker {
		assert checks.index == values.len
	}
	return result
}

fn profile_mutation(h PluginDeployment, id string, step ProfileStep, args json2.Any) ! {
	if step.method == 'remove' {
		blocked := step.blocked
		h.forget_session(id, fn [blocked] (_ string) bool { return !blocked })!
		return
	}
	mut body := args.as_map().clone()
	for field in ['agentThing', 'session', 'person'] { body.delete(field) }
	input := if step.method == 'addAgent' {
		model.encode(source_value(args, 'agent'))
	} else {
		model.encode(body)
	}
	h.edit_session(id, source_text(args, 'agentThing'), step.method, input, source_text(args, 'person'), step.at)!
}

fn profile_compare(what string, expected string, actual string) ! {
	left := model.render(model.parse_json(expected)!, .canonical)
	right := model.render(model.parse_json(actual)!, .canonical)
	if left == right { return }
	mut i := 0
	for i < left.len && i < right.len && left[i] == right[i] { i++ }
	from := if i > 50 { i - 50 } else { 0 }
	return error('${what} at ${i} expected ${left[from..].limit(170)} received ${right[from..].limit(170)}')
}

fn (mut replay ProfileReplay) perform(h PluginDeployment, step ProfileStep) ! {
	if step.method == 'reload' {
		// The worker stays up. Every view opens a fresh SQLite snapshot.
		for _, w in replay.workers { h.session_details(w.session_id())! }
		return
	}
	args := source_body(step.args)!
	if step.method == 'fence' {
		row := source_value(args, 'row')
		value := source_value(args, 'value')
		code := contracts.session_report_fence(source_flag(args, 'current'), source_text(row, 'incarnation') == source_text(args, 'worker'), source_kind(value) == 'whole', source_value(row, 'seq').i64(), source_value(value, 'seq').i64())
		assert ['stale', 'sendWhole', 'behind', 'apply'][code] == step.answer
		return
	}
	if step.method == 'recent.ofMachine' {
		list := h.recent_folders(source_text(args, 'person'), source_text(args, 'machine'))!
		profile_compare(step.method, step.view, model.encode(model.strings_any(list)))!
		return
	}
	if step.method.contains('.') {
		key := match step.method {
			'agentChoices.ofWorkspaces' { 'workspaces' }
			'settingChoices.ofAgentThings' { 'agentThings' }
			else { 'things' }
		}
		names := source_list(args, key).map(it.str())
		profile_compare(step.method, step.view, h.session_references(step.method, names)!)!
		return
	}
	id := if step.session == '' { 'missing' } else { step.session }
	// A successful runner removal stops the live worker before the
	// owner confirms retirement. A failed runner leaves its rows in place.
	if step.method == 'remove' && !step.blocked && replay.running != '' {
		held := replay.workers[replay.running] or { return error('Missing worker') }
		h.stop_worker(id, held.incarnation)!
		replay.running = ''
	}
	mut answer := 'ok'
	if step.method == 'report' {
		reply := replay.observe(h, step, args)!
		answer = reply.kind
		assert reply.seq == step.seq
	} else {
		profile_mutation(h, id, step, args) or {
			if step.answer != 'rejected' { return err }
			answer = 'rejected'
		}
	}
	if step.answer != answer { return error('Expected ${step.answer} received ${answer}') }
	mut expected := step.view
	for worker, label in replay.labels {
		expected = expected.replace('"incarnation":"${worker}"', '"incarnation":"${label}"')
	}
	profile_compare(step.method, expected, h.session_details(id)!)!
}

fn replay_profile_case(item ProfileCase) ! {
	root := os.join_path(os.temp_dir(), 'vroom-store-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut owner := &ProfileOwner{}
	h := owner.deployment(root)!
	defer { h.close() }
	mut replay := ProfileReplay{}
	for i, step in item.steps {
		replay.perform(h, step) or { return error('${item.title} at ${i + 1} ${step.method} ${err}') }
	}
}

fn test_pinned_session_store_callbacks() ! {
	text := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-session-store.json').to_string()
	trace := json2.decode[ProfileTrace](text, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 43
	mut steps, mut reports, mut refused := 0, 0, 0
	mut errors := []string{}
	for item in trace.cases {
		steps += item.steps.len
		reports += item.steps.filter(it.method == 'report').len
		refused += item.steps.filter(it.answer == 'rejected').len
		replay_profile_case(item) or { errors << err.msg() }
	}
	for message in errors { eprintln(message) }
	assert errors.len == 0
	assert steps == 289 && reports == 53 && refused == 9
	println('Pi store replay passed 43 scenarios, 289 steps, 53 worker reports and 9 refusals.')
}
