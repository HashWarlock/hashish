module roomboard

// A guarded handoff to a trusted session host. See Pi canvas/sends.ts.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, sha, str_field }
import hashish.internal.roomfs
import json2

fn escape_xml(value string) string {
	return value.replace('&', '&amp;').replace('"', '&quot;').replace('<', '&lt;').replace('>', '&gt;')
}

fn (s Hold) send_gate(epoch i64) !Authority {
	if !s.live() { return error(unavailable) }
	a := s.host.resolve(s.b.scope, s.workspace)
	match contracts.board_send_gate(s.b.scope.kind == 'person', s.workspace == s.b.scope.room,
		roomfs.valid_room(a.session) && a.session == s.workspace, a.send, a.grant(s.b.scope, s.workspace).read, epoch, a.generation) {
		0 {}
		1 { return error('forbidden') }
		2 { return error('noSession') }
		3 { return error('mayNotSend') }
		else { return error(unavailable) }
	}
	s.b.active() or { return error(unavailable) }
	s.b.finish(0, epoch)!
	return a
}

@[noinit]
pub struct Selection {
	hold    Hold
	epoch   i64
	session string
	title   string
	payload string
}

pub fn (s Hold) prepare(input json2.Any) !Selection {
	a := s.access()!
	dest := s.send_gate(a.generation)!
	if input !is map[string]json2.Any { return error(invalid) }
	d := input.as_map()
	for key, _ in d { if key !in ['region', 'note', 'requestId'] { return error(invalid) } }
	viewport_of(field(d, 'region'))!
	req := str_field(d, 'requestId')
	note := str_field(d, 'note')
	if req.len == 0 || req.len > 640 || req.contains('\x00') || !utf8.validate_str(req) || req.runes().len > 160
		|| ('note' in d && (note.len == 0 || note.len > 16000 || note.contains('\x00') || !utf8.validate_str(note) || note.runes().len > 4000))
		|| dest.title.len > 2048 || !utf8.validate_str(dest.title) || dest.title.contains('\x00') {
		return error(invalid)
	}
	return Selection{s, dest.generation, dest.session, dest.title, input.json_str()}
}

// Invoke immediately inside the receiving host's admission transaction.
// Revalidate after a worker wait. This method does no network I/O.
pub fn (p Selection) ready() !json2.Any {
	a := p.hold.send_gate(p.epoch)!
	if a.session != p.session || p.title != a.title { return error(unavailable) }
	m := json2.decode[json2.Any](p.payload, strict: true)!.as_map()
	s := p.hold.b.scope
	frame := field(m, 'region')
	r := frame.as_map()
	mut line := '<canvas-send board="' + escape_xml(s.board) + '" name="' + escape_xml(p.title) + '">\n<region'
	for k in ['x', 'y', 'w', 'h'] { line += ' ' + k + '="' + field(r, k).str() + '"' }
	line += '/>'
	if 'note' in m { line += '\n<note>' + escape_xml(str_field(m, 'note')) + '</note>' }
	data := {
		'board':     json2.Any(s.board)
		'name':      a.title
		'note':      field(m, 'note')
		'selection': {
			'kind':   json2.Any('region')
			'region': frame
		}
	}
	return {
		'text':      json2.Any(line + '\n</canvas-send>')
		'requestId': s.board + ':' + str_field(m, 'requestId')
		'whenBusy':  'followUp'
		'author':    {
			'kind':   json2.Any('person')
			'person': s.principal
			'name':   a.display_name
		}
		'entry':     {
			'kind': json2.Any('pi.canvas.send')
			'data': data
		}
	}
}

// Deliver to a private turn session. The queue holds a pseudonymous
// sender and the escaped text. A host needing the typed entry can instead
// pass ready() to its own session adapter. Never silently truncate a note.
pub fn (p Selection) dispatch(place fn (string, string, string, string, string, fn () bool) !) !string {
	input := p.ready()!
	m := input.as_map()
	b := p.hold.b
	s := b.scope
	sender := sha(s.file() + '/' + s.principal)[7..]
	key := 'canvas:' + sha(sender + '/' + str_field(m, 'requestId'))[7..]
	text := '<sender kind="person" id="' + sender + '"/>\n' + str_field(m, 'text')
	if encode(text).len > 1024 { return error(invalid) }
	frozen := digest(input)
	place(b.root, s.product, s.room, key, text, fn [p, frozen] () bool {
		check := p.ready() or { return false }
		return digest(check) == frozen
	}) or { return error(unavailable) }
	return key
}
