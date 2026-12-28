module roomterminal

// Pi packages/chord/src/node/tui/actions.ts and launcher.ts. See
// docs/vroom/PI-LICENSE. No shell or command text enters these callbacks.
import crypto.sha256
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.nativefs
import json2
import os

fn select_parts(root string, file string) ![]string {
	if root == '' || root.len >= 4096 || root.ends_with(os.path_separator)
		|| !file.starts_with(root + os.path_separator) {
		return error(action_denied)
	}
	parts := file[root.len + 1..].split(os.path_separator)
	if parts.len !in 1 .. 65 { return error(action_denied) }
	return parts
}

fn (mut r ActionRunner) ask(id i64, request chord.BridgeRequest) ! {
	if !contracts.consent_next(r.last, id) { return }
	r.last = id
	if r.pending.phase != 0 { return r.refuse(id) }
	target := chord.consent_target(request, r.columns, os.user_os() == 'windows') or { return r.refuse(id) }
	parts := if request.kind == 'attach' {
		select_parts(r.host.root, target) or { return r.refuse(id) }
	} else {
		[]string{}
	}
	r.pending = Action{
		id:      id
		kind:    request.kind
		target:  target
		parts:   parts
		token:   r.session + '-' + id.str()
		phase:   1
		checked: r.wall()
		expiry:  max_i64
	}
	if !r.renew() { return r.cancel() }
	events := r.event(kind: .request, at_ms: r.mono(), request: request, windows: os.user_os() == 'windows')!
	if !events.any(it.kind == .draw) { return r.cancel() }
}

// No file lookup occurs during the prompt. Pin a regular file under the
// host-owned root only after confirmation. Never keep the initial bytes.
fn (r &ActionRunner) capture() !Selection {
	first := nativefs.snapshot_under(r.host.root, r.pending.parts, chord.max_terminal_attachment, none)!
	if !contracts.consent_file(true, true, true, first.file.size, first.file.size, first.data.len) {
		return error(action_denied)
	}
	return Selection{first.file, sha256.sum(first.data)}
}

fn (mut r ActionRunner) answer(token string, text string) ! {
	now := r.mono()
	a := r.pending
	key := contracts.consent_key(a.phase == 1, token == a.token, a.painted, now, text == 'y' || text == 'Y')
	if key < 0 { return error(action_denied) }
	if key == 0 && !text.contains_u8(3) { return }
	if !r.renew() { return r.cancel() }
	events := r.event(kind: .input, at_ms: now, data: text)!
	if events.any(it.kind == .exit) { return }
	if key == 1 && events.any(it.kind == .no && it.ticket == a.ticket) {
		r.pending = Action{}
		value := if a.kind == 'attach' { json2.Any(json2.null) } else { json2.Any(false) }
		return r.send(kind: 'reply', id: a.id, value: value)
	}
	if key != 2 || !events.any(it.kind == .yes && it.ticket == a.ticket) { return r.cancel() }
	if !r.renew() { return r.cancel() }
	if a.kind == 'attach' {
		selected := r.capture() or { return r.cancel() }
		if !r.renew() { return r.cancel() }
		r.pending.selection = selected
	}
	r.pending.phase = 2
}

fn (r &ActionRunner) attachment() !chord.LauncherMessage {
	a := r.pending
	bound := a.selection.file
	current := nativefs.snapshot_under(r.host.root, a.parts, chord.max_terminal_attachment, bound)!
	identity := chord.prompt_file_matches(chord.PromptFileIdentity{bound.device, bound.inode},
		chord.PromptFileIdentity{current.file.device, current.file.inode}, true, current.file.size)
	content := sha256.sum(current.data) == a.selection.digest
	if !contracts.consent_file(true, identity, content, bound.size, current.file.size, current.data.len) {
		return error(action_denied)
	}
	return chord.LauncherMessage{ kind: 'attached', id: a.id, name: a.parts.last(), bytes: current.data }
}

fn (r &ActionRunner) invoke() !chord.LauncherMessage {
	a := r.pending
	match a.kind {
		'copy' { r.host.clipboard(a.target)! }
		'open' { r.host.opener(a.target)! }
		'attach' { return r.attachment()! }
		else { return error(action_denied) }
	}
	return chord.LauncherMessage{ kind: 'reply', id: a.id, value: true }
}

// Exactly one dispatch may consume this ticket. A host callback may close
// the client, take time or revoke the grant. Prepare the complete reply
// before the final check, including after any buffered terminal output.
fn (mut r ActionRunner) dispatch(token string) ! {
	if !r.renew() { return r.cancel() }
	a := r.pending
	phase := contracts.consent_dispatch(a.phase, token == a.token, r.live(), a.expiry, a.checked)
	if phase != 3 { return r.cancel() }
	r.pending.phase = phase
	msg := r.invoke() or { return r.cancel() }
	packet := chord.launcher_frame(msg)!
	r.event(kind: .done, at_ms: r.mono(), ticket: a.ticket)!
	allowed := r.renew()
	ok := contracts.consent_publish(phase, allowed, r.live(), r.pending.expiry, r.pending.checked)
	r.pending = Action{}
	if !ok { return r.refuse(a.id) }
	r.host.post(packet)!
}
