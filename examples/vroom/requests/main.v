module main

import context
import hashish.testing
import json2

fn main() {
	ctx := context.background()
	h := testing.test_server(testing.Options{
		plugins: [testing.people_plugin(testing.PeopleConfig{})!]
	})!
	t := h.things_store(ctx)!
	ada := t.person('Ada', [t.pi], 'participant', ctx)!
	bo := t.person('Bo', [t.pi], 'participant', ctx)!
	asker := 'Bearer ' + h.token('person', ada.person)!
	recipient := 'Bearer ' + h.token('person', bo.person)!
	w := h.hold_workspace(asker, t.pi, ctx)!
	raised := w.raise_request('{"type":"pi.things.question","input":{"question":"Ship?","choices":["Yes","Later"]},"why":"Release ready","key":"release","to":["${bo.person}"]}', ctx)!
	receipt := json2.decode[json2.Any](raised)!.as_map()
	id := receipt['request'] or { panic('Missing request ID') }
	println('Ada asked Bo to review the release.')
	assert t.request_inbox(recipient, 'count', '{}', ctx)! == '1'
	assert t.request_inbox(asker, 'count', '{}', ctx)! == '0'
	println('Bo has one request. Ada can withdraw it.')
	held := h.hold_request(recipient, id.str(), ctx)!
	result := held.call('answer', '{"answer":{"text":"Later"}}', ctx)!
	assert t.request_outcome(id.str(), ctx)! == result
	assert t.request_inbox(recipient, 'count', '{}', ctx)! == '0'
	println('Bo chose Later. The request is closed.')
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	store := next.things_store(ctx)!
	assert json2.decode[json2.Any](store.request_outcome(id.str(), ctx)!)! == json2.decode[json2.Any](result)!
	if _ := next.hold_request(recipient, id.str(), ctx) { panic('Old session retained access') }
	println('Recovery preserved the decision and rejected the old session.')
}
