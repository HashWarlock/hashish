module engine

import json2

// Interactive reads cannot drift to a different subject or product. The
// credentials are resolved by the host for each request, never copied here.
pub struct TerminalSource {
	root    string
	host    Host
	product string
}

pub fn terminal_source(root string, policy string) !TerminalSource {
	host := harness_host(policy)
	user := host.identify()!.principal()!
	session := Host{ ...host, user: user }
	h := session.open(root, false)!
	h.grants(user, session.actor)!
	return TerminalSource{root, session, h.broker.product_id}
}

pub fn (s TerminalSource) read(id string, revision int, last int) !json2.Any {
	mut input := map[string]json2.Any{}
	if id != '' {
		mut page := {
			'limit': json2.Any(20)
		}
		if revision > 0 { page['atRevision'] = revision }
		if last > 0 { page['maxEntry'] = last }
		input['entries'] = page
		input['id'] = id
	}
	return s.host.call(s.root, Operation{
		action:  'vroom.cli'
		request: {
			'product': json2.Any(s.product)
			'tool':    json2.Any('vroom.read')
			'args':    input
		}
	})!
}
