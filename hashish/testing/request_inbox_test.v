module testing

import context
import hashish.internal.chord
import hashish.internal.model { digest, encode, field, render, str_field, strings_any }
import json2
import rand
import time

struct InboxTrace {
	revision string
	start    i64
	cases    []InboxScenario
}

struct InboxScenario {
	suite  string
	line   int
	title  string
	minted []string
	steps  []InboxStep
}

struct InboxStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

@[heap]
struct InboxProbe {
mut:
	now       i64 = 1735689600000
	decisions int
	forbidden int
}

fn translated_question(raw string, from int) !string {
	assert from == 1
	return encode({
		'question': field(thing_args(raw)!, 'text')
	})
}

fn translated_vote(raw string, from int) !string {
	assert from == 1
	row := thing_args(raw)!
	if 'choice' in row {
		return encode({
			'vote': field(row, 'choice')
		})
	}
	return match str_field(row, 'text') {
		'Yes' { '{"vote":"Approve"}' }
		'No' { '{"vote":"Reject"}' }
		else { return error('no equivalent') }
	}
}

fn translated_field(name string, from int) !string {
	assert from == 1
	return if name in ['choice', 'text'] { 'vote' } else { name }
}

fn copy_value(raw string, from int) !string {
	assert from == 1
	return raw
}

type InboxHook = fn (string) !string

fn (mut p InboxProbe) form(spec map[string]json2.Any) !RequestForm {
	mut migration := ?RequestMigration(none)
	match str_field(spec, 'migration') {
		'copy' { migration = RequestMigration{ input: copy_value, answer: copy_value } }
		'choice', 'vote' {
			migration = RequestMigration{ input: translated_question, answer: translated_vote, majority_field: translated_field }
		}
		'forbidden' {
			trap := fn [mut p] (raw string, from int) !string {
				p.forbidden++
				return error('rejected proposal invoked')
			}
			migration = RequestMigration{ input: trap, answer: trap }
		}
		'' {}
		else { return error('unknown migration') }
	}
	mut decide := ?InboxHook(none)
	match str_field(spec, 'custom') {
		'yes' {
			decide = fn [mut p] (raw string) !string {
				p.decisions++
				return 'true'
			}
		}
		'zero' {
			decide = fn (raw string) !string {
				return if field(thing_args(raw)!, 'expired') == json2.Any(true) { '0' } else { '' }
			}
		}
		'' {}
		else { return error('unknown resolver') }
	}
	mut describe := ?InboxHook(none)
	match str_field(spec, 'describe') {
		'text' { describe = fn (raw string) !string { return str_field(thing_args(raw)!, 'text') } }
		'current' {
			describe = fn (raw string) !string {
				return 'Current: ' + str_field(thing_args(raw)!, 'question')
			}
		}
		'' {}
		else { return error('unknown description') }
	}
	return RequestForm{
		shape:         .declared
		version:       field(spec, 'version').int()
		input_schema:  str_field(spec, 'input_schema')
		answer_schema: str_field(spec, 'answer_schema')
		result_schema: str_field(spec, 'result_schema')
		title:         str_field(spec, 'title')
		tally:         if 'tally' in spec { str_field(spec, 'tally') } else { 'always' }
		lasts:         if 'lasts' in spec {
			people_time(field(spec, 'lasts'))!
		} else {
			question_duration
		}
		rule:          str_field(spec, 'rule')
		describe:      describe
		migrate:       migration
		decide:        decide
	}
}

fn (mut p InboxProbe) declaration(method string, args map[string]json2.Any) !string {
	spec := if method == 'define' { args } else { field(args, 'spec').as_map() }
	decl := define_request(str_field(spec, 'plugin'), str_field(spec, 'short'), p.form(spec)!)!
	if method == 'define' {
		return encode({
			'name':        json2.Any(decl.name)
			'version':     decl.form.version
			'fingerprint': decl.fingerprint
			'lasts':       decl.form.lasts
			'tally':       decl.form.tally
			'atLeast':     'participant'
		})
	}
	values := field(args, 'values').as_array()
	version := if values.len == 2 { values[1].int() } else { decl.form.version }
	raw := if field(args, 'missing') == json2.Any(true) { '' } else { encode(values[0]) }
	match method {
		'inputAt' { return decl.input_at(raw, version)! }
		'answerAt' { return decl.answer_at(raw, version)! }
		'ruleFor' { return decl.form.rule }
		'ruleAt' { return decl.rule_at(encode(values[1]), values[2].int())! }
		'describeInput' { return json2.encode(decl.describe_input(raw)!) }
		'decide' {
			result := decl.decide_custom(encode(values[2]))!
			return if result == '' { 'null' } else { '{"kind":"resolved","result":' + result + '}' }
		}
		else { return error('unknown type operation') }
	}
}

fn (mut p InboxProbe) install(t TestThings, args map[string]json2.Any, ctx context.Context) !string {
	plugin := str_field(args, 'plugin')
	mut forms := map[string]RequestForm{}
	mut names := []string{}
	for item in field(args, 'entries').as_array() {
		spec := item.as_map()
		assert str_field(spec, 'plugin') == plugin
		short := str_field(spec, 'short')
		forms[short] = p.form(spec)!
		names << short
	}
	refused := t.serve_request_types(plugin, forms, ctx)!
	mut stored := []json2.Any{}
	for short in names {
		name := plugin + '.' + short
		stored << thing_json(t.recorded_request(name, ctx)!)!
		if name in refused {
			if _ := t.registered_request(name, ctx) {
				assert false, name
			}
		} else {
			active := t.registered_request(name, ctx)!
			assert active.form.rule == forms[short].rule && active.name == name
		}
	}
	return encode({
		'refused': json2.Any(strings_any(refused))
		'forms':   stored
	})
}

// Pi seeds the SQL tables directly with single-digit request keys.
// Preserve their order using a disjoint namespace of valid UUIDv7 keys.
fn inbox_key(id string) string {
	if id.len == 1 && id[0].is_digit() { return '00000000-0000-7000-9000-00000000000' + id }
	return id
}

fn inbox_state(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn inbox_seed(h Host, args map[string]json2.Any) ! {
	before := inbox_state(h)!
	mut put := map[string]json2.Any{}
	for entry in field(args, 'rows').as_array() {
		src := entry.as_map()
		mut row := map[string]json2.Any{}
		for key in ['workspace', 'type', 'version', 'tally', 'input', 'by', 'key', 'why', 'raisedAt',
			'expiresAt', 'rule', 'outcome'] {
			row[key] = field(src, key)
		}
		number := str_field(src, 'request')
		id := inbox_key(number)
		row['request'] = id
		row['shape'] = 'declared'
		row['removed'] = 0
		if question_closed(row) {
			mut outcome := field(src, 'outcome').as_map().clone()
			assert str_field(outcome, 'request') == number
			outcome['request'] = id
			row['outcome'] = outcome
		}
		session := str_field(src, 'session')
		if session != '' {
			origin := field(src, 'origin').as_map()
			row['transcript'] = field(field(args, 'transcripts').as_map(), session)
			row['conversation'] = {
				'session':   field(src, 'session')
				'key':       field(origin, 'conversation')
				'toolCall':  field(origin, 'toolCall')
				'entry':     field(src, 'entry')
				'ancestors': field(src, 'ancestors')
			}
		}
		mut members := []string{}
		mut observers := []string{}
		mut replies := map[string]json2.Any{}
		for item in field(args, 'members').as_array() {
			member := item.as_map()
			if str_field(member, 'request') != number { continue }
			person := str_field(member, 'person')
			if field(member, 'eligible') == json2.Any(true) {
				members << person
			} else {
				observers << person
			}
			if field(member, 'reply') == json2.Any(json2.null) { continue }
			mut reply := field(member, 'reply').as_map().clone()
			reply['at'] = field(member, 'respondedAt')
			if value := reply['value'] {
				reply['answer'] = value
				reply.delete('value')
			}
			replies[person] = json2.Any(reply)
		}
		members.sort()
		observers.sort()
		row['members'] = strings_any(members)
		row['observers'] = strings_any(observers)
		row['replies'] = replies
		put['request/' + id] = json2.Any(row)
	}
	chord.commit(h.runtime.dirs.state, record_scope, directory_object, before.revision, rand.uuid_v4(), digest(json2.Any(put)), put, [])!
}

struct InboxReplay {
mut:
	h            Host
	t            TestThings
	ids          map[string]string
	headers      map[string]string
	rev          string
	expected_rev string
}

fn (r &InboxReplay) bind(raw string) string {
	mut out := raw
	for old, id in r.ids { out = out.replace(old, id) }
	return out
}

fn (mut r InboxReplay) play(mut probe InboxProbe, method string, raw string, ctx context.Context) !string {
	args := thing_args(raw)!
	t := r.t
	match method {
		'install' { return probe.install(t, args, ctx)! }
		'seed' {
			inbox_seed(r.h, args)!
			return 'null'
		}
		'restart' {
			before := inbox_state(r.h)!
			r.h = r.h.restart()!
			r.t = r.h.things_store(ctx)!
			r.headers.clear()
			after := inbox_state(r.h)!
			assert after.revision == before.revision
			for key, value in before.docs {
				if key.starts_with(request_form_prefix) {
					name := str_field(value.as_map(), 'type')
					assert field(after.docs, key) == value
					if _ := r.t.registered_request(name, ctx) {
						assert false, name
					}
				}
			}
			return 'null'
		}
		'clock' {
			probe.now = people_time(field(args, 'now'))!
			return 'null'
		}
		'beginRestore' {
			assert t.begin_request_restore(ctx)! != ''
			return 'null'
		}
		'denied' {
			header := if str_field(args, 'kind') == 'worker' {
				'Bearer ' + r.h.token('worker', 'worker')!
			} else {
				''
			}
			return t.request_inbox(header, 'count', '{}', ctx)!
		}
		'make', 'makeWorkspace', 'createPerson', 'setRole' { return t.call(method, raw, ctx)! }
		'raiseAsServer' { return t.raise_as_server(raw, ctx)! }
		'page', 'actionablePage', 'revision', 'count', 'read', 'answer' {
			person := str_field(args, 'person')
			if person !in r.headers { r.headers[person] = 'Bearer ' + r.h.token('person', person)! }
			header := r.headers[person]
			mut ask := if 'args' in args {
				field(args, 'args').as_map().clone()
			} else {
				map[string]json2.Any{}
			}
			if 'after' in ask { ask['after'] = inbox_key(str_field(ask, 'after')) }
			if method in ['read', 'answer'] {
				held := r.h.hold_request(header, inbox_key(str_field(args, 'request')), ctx)!
				return held.call(method, encode(ask), ctx)!
			}
			answer := t.request_inbox(header, method, encode(ask), ctx)!
			if method == 'count' {
				dir := t.service.directory or { return error(unavailable) }
				assert dir.settings.inbox_reads == field(args, 'reads').int(), raw
			}
			return answer
		}
		else { return probe.declaration(method, args)! }
	}
}

fn inbox_diff(a string, b string) string {
	mut index := 0
	for index < a.len && index < b.len && a[index] == b[index] { index++ }
	start := if index < 36 { 0 } else { index - 36 }
	return ' at offset ' + index.str() + ' got ' + a[start..].limit(145) + ' expected ' + b[start..].limit(145)
}

fn replay_inbox(c InboxScenario, start i64) ! {
	ctx := context.background()
	mut probe := &InboxProbe{ now: start }
	h := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'
			now:  fn [mut probe] () i64 { return probe.now }
		})!]
	})!
	t := h.things_store(ctx)!
	mut r := InboxReplay{
		h:   h
		t:   t
		ids: {
			c.minted[0]: t.owner(ctx)!.person
		}
	}
	defer { r.h.close() or {} }
	for index, step in c.steps {
		where := c.suite + ':' + c.line.str() + ' step ' + index.str() + ' ' + step.method
		before := inbox_state(r.h)!
		raw := r.bind(step.args)
		mut answer := r.play(mut probe, step.method, raw, ctx) or {
			assert step.refused, where + ' ' + err.msg() + ' ' + raw.limit(175)
			if step.answer != 'null' {
				assert err.msg() == thing_json(step.answer)!.str(), where
			}
			assert inbox_state(r.h)!.revision == before.revision && r.ids.len == step.minted, where
			continue
		}
		assert !step.refused, where + ' accepted ' + raw
		if step.minted > r.ids.len {
			assert step.minted == r.ids.len + 1, where
			value := thing_json(answer)!
			id := if value is string { value.str() } else { str_field(value.as_map(), 'request') }
			assert directory_id(id) && id > r.ids[c.minted[r.ids.len - 1]], where
			r.ids[c.minted[r.ids.len]] = id
		}
		expected := r.bind(step.answer)
		if step.method in ['read', 'count', 'page', 'actionablePage', 'revision', 'define', 'ruleFor',
			'ruleAt', 'inputAt', 'answerAt', 'describeInput', 'decide'] {
			assert inbox_state(r.h)!.revision == before.revision, where
		}
		if step.method == 'install' {
			after := inbox_state(r.h)!
			for key, data in before.docs {
				if key.starts_with('request/') {
					assert field(after.docs, key) == data, where
				}
			}
		}
		if step.method == 'revision' {
			assert answer !in ['', '""'] && (answer == r.rev) == (expected == r.expected_rev), where
			r.rev = answer
			r.expected_rev = expected
			continue
		}
		for i in 0 .. 10 { answer = answer.replace(inbox_key(i.str()), i.str()) }
		actual := render(thing_json(answer)!, .canonical)
		want := render(thing_json(expected)!, .canonical)
		assert actual == want, where + inbox_diff(actual, want)
		assert probe.forbidden == 0, where
	}
	assert r.ids.len == c.minted.len
	assert probe.decisions == int(c.title.starts_with('an open custom request'))
}

fn inbox_scenarios(first int, last int) ! {
	ref := json2.decode[InboxTrace]($embed_file('testdata/request_inbox.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.cases.len == 17
	mut total := 0
	mut denied := 0
	mut timer := time.new_stopwatch()
	for i, c in ref.cases {
		if i >= first && i < last { replay_inbox(c, ref.start)! }
		total += c.steps.len
		denied += c.steps.filter(it.refused).len
	}
	assert total == 211 && denied == 12
	println('PASS request steps, callbacks ${first + 1} to ${last} in ${timer.elapsed().milliseconds()} ms')
}

fn test_request_type_declarations() ! { inbox_scenarios(0, 5)! }

fn test_request_registration_and_restart() ! { inbox_scenarios(5, 8)! }

fn test_request_inbox_visibility() ! { inbox_scenarios(8, 10)! }

fn test_request_inbox_cursor() ! { inbox_scenarios(10, 11)! }

fn test_request_inbox_transcript() ! { inbox_scenarios(11, 12)! }

fn test_request_inbox_rejected_upgrade() ! { inbox_scenarios(12, 13)! }

fn test_request_inbox_historical_result() ! { inbox_scenarios(13, 14)! }

fn test_request_inbox_unreadable_vote() ! { inbox_scenarios(14, 15)! }

fn test_request_inbox_removed_resolver() ! { inbox_scenarios(15, 16)! }

fn test_request_inbox_count_work() ! { inbox_scenarios(16, 17)! }

fn count_samples(t TestThings, header string, n int, reads int, ctx context.Context) ![]i64 {
	mut samples := []i64{}
	d := t.service.directory or { return error(unavailable) }
	for i in 0 .. 35 {
		watch := time.new_stopwatch()
		result := t.request_inbox(header, 'count', '{}', ctx)!
		delay := watch.elapsed().microseconds()
		assert result == n.str() && d.settings.inbox_reads == reads
		if i >= 5 { samples << delay }
	}
	return samples
}

fn test_form_reload_limits_and_count_latency() ! {
	ctx := context.background()
	original := RequestForm{
		shape:         .declared
		input_schema:  '{"type":"object","properties":{"text":{"type":"string"}},"required":["text"],"additionalProperties":false}'
		answer_schema: '{"type":"object","properties":{"text":{"type":"string"}},"required":["text"],"additionalProperties":false}'
		tally:         'when-closed'
		rule:          '{"kind":"majority","field":"text"}'
	}
	newer := RequestForm{
		...original
		version:       2
		input_schema:  request_prompt_schema
		answer_schema: '{"type":"object","properties":{"vote":{"anyOf":[{"type":"string","const":"Approve"},{"type":"string","const":"Reject"}]}},"required":["vote"],"additionalProperties":false}'
		migrate:       RequestMigration{ input: translated_question, answer: translated_vote, majority_field: translated_field }
		rule:          '{"kind":"majority","field":"vote"}'
	}
	plugin := 'test.approval'
	name := plugin + '.poll'
	h := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:          'ann'
			request_forms: {
				name: original
			}
		})!]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	ada := 'Bearer ' + h.token('person', t.person('Ada', ['pi'], 'participant', ctx)!.person)!
	bo := 'Bearer ' + h.token('person', t.person('Bo', ['pi'], 'participant', ctx)!.person)!
	assert t.serve_request_types(plugin, {
		'poll': original
	}, ctx)! == []
	raised := t.raise_as_server('{"type":"test.approval.poll","input":{"text":"Ship?"},"workspace":"pi","by":{"kind":"plugin","plugin":"test.approval"},"why":"Release"}', ctx)!
	id := str_field(thing_args(raised)!, 'request')
	held := h.hold_request(ada, id, ctx)!
	assert held.call('answer', '{"answer":{"text":"Yes"}}', ctx)! == 'null'
	saved := inbox_state(h)!
	current := count_samples(t, bo, 1, 1, ctx)!
	assert t.serve_request_types(plugin, {
		'poll': original
	}, ctx)! == []
	if _ := t.serve_request_types(plugin, {
		'poll':           newer
		'foreign.member': original
	}, ctx) {
		assert false
	}
	assert inbox_state(h)!.revision == saved.revision
	assert t.serve_request_types(plugin, {
		'poll': newer
	}, ctx)! == []
	migrating := count_samples(t, bo, 1, 2, ctx)!
	assert field(inbox_state(h)!.docs, 'request/' + id) == field(saved.docs, 'request/' + id)
	assert 'answers' !in thing_args(held.call('read', '{}', ctx)!)!
	mut probe := &InboxProbe{}
	trap := fn [mut probe] (raw string, from int) !string {
		probe.forbidden++
		return raw
	}
	wrong := RequestForm{ ...original, version: 2, migrate: RequestMigration{ input: trap, answer: trap } }
	accepted := t.recorded_request(name, ctx)!
	assert t.serve_request_types(plugin, {
		'poll': wrong
	}, ctx)! == [name]
	assert t.request_inbox(bo, 'count', '{}', ctx)! == '0'
	assert field(thing_args(held.call('read', '{}', ctx)!)!, 'available') == json2.Any(false)
	if _ := held.call('answer', '{"answer":{"text":"No"}}', ctx) {
		assert false
	}
	assert probe.forbidden == 0 && t.recorded_request(name, ctx)! == accepted
	h.reload_people(ctx)!
	if _ := t.registered_request(name, ctx) {
		assert false
	}
	reloaded := h.things_store(ctx)!
	assert reloaded.recorded_request(name, ctx)! == accepted
	if _ := reloaded.registered_request(name, ctx) {
		assert false
	}
	assert reloaded.request_inbox(bo, 'count', '{}', ctx)! == '0'
	assert reloaded.serve_request_types(plugin, {
		'poll': newer
	}, ctx)! == []
	assert reloaded.request_inbox(bo, 'count', '{}', ctx)! == '1'
	other := h.hold_request(bo, id, ctx)!
	if _ := other.call('answer', '{"answer":{"vote":"Maybe"}}', ctx) {
		assert false
	}
	outcome := thing_args(other.call('answer', '{"answer":{"vote":"Approve"}}', ctx)!)!
	assert str_field(field(outcome, 'result').as_map(), 'value') == 'Approve'
	assert field(outcome, 'answers').as_array().len == 2
	assert reloaded.request_inbox(bo, 'count', '{}', ctx)! == '0'
	println('PASS held reads, incompatible migration quarantine, reload and mixed-version settlement')
	println('Count timings (microseconds) ' + json2.encode({
		'current':   current
		'migrating': migrating
	}))
}
