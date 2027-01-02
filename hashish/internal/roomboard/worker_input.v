module roomboard

// Typed board input as in Pi harness/contract.ts (inputDraft).
// Publishing a name and principal to the model requires a distinct grant.
import hashish.internal.model { board_sender, digest, field, sha, str_field }
import json2

fn (p Selection) frozen_entry() !(string, json2.Any) {
	input := p.ready()!.as_map()
	authority := p.hold.send_gate(p.epoch)!
	if authority.session != p.session || authority.title != p.title
		|| authority.display_name != str_field(field(input, 'author').as_map(), 'name') {
		return error(unavailable)
	}
	scope := p.hold.b.scope
	sender := sha(scope.file() + '/' + scope.principal)
	key := 'drawn:' + sha(sender + '/' + str_field(input, 'requestId'))[7..]
	author := if authority.share_sender {
		field(input, 'author')
	} else {
		json2.Any({
			'kind':   json2.Any('person')
			'person': sender
			'name':   'Contributor'
		})
	}
	m := author.as_map()
	first := board_sender(str_field(m, 'person'), str_field(m, 'name'))
	body := field(input, 'entry').as_map()
	draft := json2.Any({
		'type':    json2.Any('input')
		'entry':   {
			'kind': field(body, 'kind')
			'data': {
				'harness': json2.Any('drawn')
				'author':  author
				'drawn':   field(body, 'data')
			}
		}
		'content': [json2.Any({
			'type': json2.Any('text')
			'text': first
		}), json2.Any({
			'type': json2.Any('text')
			'text': field(input, 'text')
		})]
		'onAbort': 'keep'
	})
	return key, draft
}

// The trusted session adapter must call current under its transaction
// lock. Never accept a user-authored entry or an externally supplied key.
pub fn (p Selection) dispatch_entry(place fn (string, string, string, string, json2.Any, fn () bool) !) !string {
	key, draft := p.frozen_entry()!
	frozen := digest(draft)
	s := p.hold.b
	place(s.root, s.scope.product, s.scope.room, key, draft, fn [p, key, frozen] () bool {
		now, value := p.frozen_entry() or { return false }
		return now == key && digest(value) == frozen
	}) or { return error(unavailable) }
	return key
}

// Read only the receipt for this exact selection. The receiver must
// check current under its read lock, just as it would during admission.
pub fn (p Selection) read_entry(fetch fn (string, string, string, string, json2.Any, fn () bool) !json2.Any) !json2.Any {
	key, draft := p.frozen_entry()!
	frozen := digest(draft)
	s := p.hold.b
	return fetch(s.root, s.scope.product, s.scope.room, key, draft, fn [p, key, frozen] () bool {
		now, value := p.frozen_entry() or { return false }
		return now == key && digest(value) == frozen
	}) or { return error(unavailable) }
}
