module roomcoding

// Pi coding/app-route.ts and open-dialog.ts (MIT, docs/vroom/PI-LICENSE).
// Parse the app's portion of a resolved page. Names remain opaque and
// convey no permission to load a workspace, conversation, request or tool.
import hashish.internal.contracts
import hashish.internal.roomregistry

pub struct Route {
pub:
	kind         string
	request      string
	place        string
	part         string
	thing        string
	conversation string
	entry        i64
	inner        []string
}

fn area(piece []string) ?Route {
	if piece.len < 2 || piece[1] == '' { return none }
	match piece[0] {
		'~side' { return Route{ kind: 'side', part: piece[1], inner: piece[2..].clone() } }
		'~thing' { return Route{ kind: 'thing', thing: piece[1], inner: piece[2..].clone() } }
		else { return none }
	}
}

fn conversation_key(value string) bool {
	return contracts.coding_key(value.len, value.len > 0 && value[0] != `0`,
		value.len <= 20 && value.bytes().all(it.is_digit()))
}

pub fn route(piece []string) ?Route {
	if piece.len == 0 { return Route{ kind: 'main' } }
	match piece[0] {
		'~settings' {
			if piece.len != 1 { return none }
			return Route{ kind: 'settings' }
		}
		'~inbox' {
			if piece.len == 1 { return Route{ kind: 'inbox' } }
			if piece.len != 2 || piece[1] == '' { return none }
			return Route{ kind: 'inbox', request: piece[1] }
		}
		'~new' {
			if piece.len != 2 { return none }
			return Route{ kind: 'start', place: piece[1] }
		}
		'~c' {
			if piece.len < 2 || !conversation_key(piece[1]) { return none }
			// Whole-conversation links predate tab-only subagents. Keep
			// the area view, without granting a subagent its own screen.
			if piece.len == 2 { return Route{ kind: 'main' } }
			if piece[2] != '~entry' { return area(piece[2..]) }
			if piece.len != 4 || piece[3].len > 16 { return none }
			n := piece[3].i64()
			if !contracts.coding_entry(n, n.str() == piece[3]) { return none }
			return Route{ kind: 'message', conversation: piece[1], entry: n }
		}
		'~entry' { return none }
		'~side', '~thing' { return area(piece) }
		else { return Route{ kind: 'main', inner: piece.clone() } }
	}
}

// Return just the app prefix. A hosted view appends its own inner piece.
pub fn (r Route) prefix() ?[]string {
	match r.kind {
		'main' { return []string{} }
		'settings' { return ['~settings'] }
		'inbox' { return if r.request == '' { ['~inbox'] } else { ['~inbox', r.request] } }
		'start' { return ['~new', r.place] }
		'side' {
			if r.part != '' { return ['~side', r.part] }
		}
		'thing' {
			if r.thing != '' { return ['~thing', r.thing] }
		}
		'message' {
			if conversation_key(r.conversation) && contracts.coding_entry(r.entry, true) {
				return ['~c', r.conversation, '~entry', r.entry.str()]
			}
		}
		else {}
	}
	return none
}

pub fn (r Route) addressed_message(session string, page roomregistry.PageRoute) ?i64 {
	actual := route(page.piece) or { return none }
	entry := contracts.coding_reveal(r.kind == 'message' && actual.kind == 'message',
		page.kind == 'target' && page.target.kind == 'workspace',
		session != '' && page.target.workspace == session,
		page.face.kind == 'app' && page.face.id == 'pi.coding.app',
		actual.conversation == r.conversation, r.entry, actual.entry)
	if entry <= 0 { return none }
	return entry
}

pub fn close_dialog(open string, which string) string {
	return if contracts.coding_dismiss(open != '', open == which) { '' } else { open }
}
