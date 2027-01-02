module testing

import hashish.internal.model { encode, render, str_field }
import json2

struct PinnedCallers {
	revision string
	titles   []string
	original int
	cases    []CallerCase
}

struct CallerCase {
	method  string
	input   string
	answer  string
	refused bool
}

fn caller_repr(c ThingCaller) string {
	if c.kind == 'server' { return '{"kind":"server"}' }
	key := if c.kind == 'agent' { 'session' } else { 'person' }
	return encode({
		'kind': json2.Any(c.kind)
		key:    c.id
	})
}

fn replay_caller(step CallerCase) !string {
	if step.method == 'callerOfKey' {
		key := json2.decode[string](step.input)!
		return caller_repr(thing_caller_of_key(key)!)
	}
	if step.method == 'askerOfKey' {
		key := json2.decode[string](step.input)!
		asked := thing_asker_of_key(key)!
		if c := asked.caller { return caller_repr(c) }
		return '{"kind":"new-agents"}'
	}
	row := thing_args(step.input)!
	kind := str_field(row, 'kind')
	id := str_field(row, if kind == 'person' { 'person' } else { 'session' })
	principal := Actor{ kind: kind, id: id }
	return match step.method {
		'callerOf' { caller_repr(thing_caller_of(step.input)!) }
		'callerKeyOf' { json2.encode(ThingCaller{kind, id}.key()) }
		'callerOfPrincipal' { caller_repr(principal.thing_caller()!) }
		'actorOfPrincipal' { principal.thing_author()! }
		'sourceOfPrincipal' { principal.thing_source()! }
		'actsAs' { thing_acts_as(step.input)! }
		else { return error('Unrecognized caller operation') }
	}
}

fn test_pinned_thing_caller_conversions() ! {
	trace := json2.decode[PinnedCallers]($embed_file('testdata/pi-thing-callers.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.titles.len == 2 && trace.original == 11 && trace.cases.len == 59
	assert trace.cases.filter(it.refused).len == 8
	for step in trace.cases {
		if step.refused {
			assert step.method == 'callerOfKey'
			if _ := replay_caller(step) {
				assert false
			}
			continue
		}
		actual := replay_caller(step)!
		assert render(thing_json(actual)!, .canonical) == render(thing_json(step.answer)!, .canonical), step.method
	}
	println('Caller identities | 2 original tests, 11 original calls, 48 additional calls, 8 refusals matched')
}

fn test_caller_keys_never_authenticate_or_reveal_sessions() ! {
	host := test_server(Options{})!
	defer { host.close() or {} }
	for kind in ['person', 'worker'] {
		raw := host.token(kind, 'ann')!
		actor := host.authenticate('Bearer ' + raw) or { return error('Missing test caller') }
		c := actor.thing_caller()!
		assert c == thing_caller_of_key(c.key())!
		assert c.kind == if kind == 'person' { 'person' } else { 'agent' }
		author := actor.thing_author()!
		assert !author.contains(raw)
		if actor.sign_in != '' {
			assert !author.contains(actor.sign_in)
		}
		assert thing_caller_of(author)! == c
		assert actor.thing_source()! == '{"kind":"manual"}'
		if _ := host.authenticate('Bearer ' + c.key()) {
			assert false
		}
	}
	if _ := host.authenticate('Bearer server') {
		assert false
	}
	if _ := thing_asker_of_key('group:everyone') {
		assert false
	}
	for invalid in ['{}', '{"kind":"server"}', '{"kind":"group","group":"g"}',
		'{"kind":"agent","person":"p"}', '{"kind":"worker","session":"s"}',
		'{"kind":"plugin","plugin":"pi.things","caller":"server"}', '{"kind":"system","as":"root"}',
		'{"kind":"person","kind":"manual"}'] {
		if _ := thing_caller_of(invalid) {
			assert false
		}
		if _ := thing_acts_as(invalid) {
			assert false
		}
	}
	println('Caller metadata | stored keys cannot authenticate, unknown sources refused and sign-ins excluded')
}
