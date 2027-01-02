module testing

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomplugins
import json2
import rand

fn probe_body(actor Actor) string {
	if actor.kind == 'person' {
		return json2.encode({'kind': 'person', 'person': actor.id, 'signIn': actor.sign_in})
	}
	return json2.encode({'kind': 'worker', 'session': actor.id})
}

// A single prebound fixture object, hold 1, with a one-call window.
// Origin wrappers, binary attachments and caller-supplied principals
// cannot select the actor or bypass server-side command lookup.
fn site_message(tuple []json2.Any) ![]u8 {
	data := chord.encode_binary(chord.LinkFrame{tuple: tuple})!
	if data.len > 16384 { return error(unavailable) }
	return data
}

fn site_hello() ![]u8 {
	return site_message([json2.Any('h'), json2.Any(chord.link_protocol), json2.Any(rand.uuid_v4()), json2.Any(1)])!
}

fn site_opened(fields []json2.Any) bool {
	return fields.len in [3, 4] && fields[0].str() == 'h' && fields[1].i64() == chord.link_protocol
}

fn site_part(value json2.Any) json2.Any {
	return json2.Any([json2.Any(0), value])
}

fn site_value(part json2.Any) !json2.Any {
	values := part.as_array()
	if values.len != 2 || values[0].i64() != 0 { return error(unavailable) }
	return values[1]
}

fn (site Loopback) answer(req Probe, expected int, data []u8) ![]u8 {
	s := site.host.instance
	s.enter()!
	defer { s.work.done() }
	fields := chord.decode_binary(data)!.tuple
	if expected == 0 {
		if !site_opened(fields) { return error(unavailable) }
		return site_hello()!
	}
	if fields.len != 5 || !contracts.fixture_dispatch(site.host.authenticate(req.bearer) != none,
		site.accepts(req.host), fields[0].str() == 'c', fields[2].i64() == 1,
		fields[1].i64(), expected, fields[3].i64()) { return error(unavailable) }
	value := site_value(fields[4])!
	answer := site.invoke(req, fields[3].int(), value) or {
		return site_message([json2.Any('e'), fields[1], json2.Any({
			'kind': json2.Any('plugin')
			'code': json2.Any('unavailable')
			'message': json2.Any(unavailable)
		})])!
	}
	return site_message([json2.Any('r'), fields[1], site_part(answer)])!
}

fn (site Loopback) invoke(req Probe, method int, value json2.Any) !json2.Any {
	h := site.host
	actor := h.authenticate(req.bearer) or { return error(unavailable) }
	if method == 0 && value is json2.Null {
		return model.parse_json(probe_body(actor))!
	}
	if method == 1 {
		if value !is []json2.Any { return error(unavailable) }
		args := value.as_array()
		if args.len != 2 || args[0] !is string || !label(args[0].str()) { return error(unavailable) }
		// The retention probe keeps this socket open through every generation.
		// As for swap_read, keep temporary strong pointers off its long-lived
		// stack. Join before returning the reply or accepting another command.
		if site.isolate_commands {
			call := spawn h.command(req.bearer, args[0].str(), args[1])
			return call.wait()!
		}
		return h.command(req.bearer, args[0].str(), args[1])!
	}
	authorize := site.options.authorize or { return error(unavailable) }
	if !h.instance.tree.intact() { return error(unavailable) }
	addresses := roomplugins.public_addresses(h.runtime.dirs.data, site.options.other, fn [authorize, h, actor, req] (edit bool) AddressGrant {
		if h.authenticate(req.bearer) == none || !h.instance.tree.intact() { return AddressGrant{} }
		return authorize(actor, edit)
	})!
	if method == 2 && value is json2.Null {
		view := addresses.view()!
		return model.parse_json(json2.encode(view))!
	}
	if method != 3 || value !is map[string]json2.Any { return error(unavailable) }
	body := value.as_map()
	if body.len != 2 { return error(unavailable) }
	for key in ['add', 'remove'] {
		list := body[key] or { return error(unavailable) }
		if list !is []json2.Any || list.as_array().len > 32 || list.as_array().any(it !is string) {
			return error(unavailable)
		}
	}
	change := AddressChange{model.string_list(body, 'add'), model.string_list(body, 'remove')}
	return json2.Any(model.strings_any(addresses.change(change)!))
}
