module roomreviews

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.roomroles
import json2
import os
import rand
import time

// The authenticated host chooses the session and target workspace.
// An omitted workspace means the worker's own session. A worker for
// a different place can only make a document there by explicit request.
pub struct WorkerScope {
pub:
	root      string
	product   string
	session   string
	workspace string
	principal string
}

pub struct WorkerCheck {
pub:
	product   string
	session   string
	workspace string
	principal string
	document  string
	tool      string
}

pub struct WorkerGrant {
pub:
	member     bool
	work       bool
	approved   bool
	context    bool
	role       string
	epoch      i64
	expires_ms i64
}

@[noinit]
pub struct DocumentWorker {
	scope WorkerScope
	check fn (WorkerCheck) WorkerGrant @[required]
}

pub fn (_ DocumentWorker) str() string { return '[private document worker]' }

const document_prefix = 'pi__markdown_documents__document__'
const worker_tools = ['read', 'write', 'make', 'edit']

pub fn document_worker(scope WorkerScope, check fn (WorkerCheck) WorkerGrant) !DocumentWorker {
	workspace := if scope.workspace == '' { scope.session } else { scope.workspace }
	if !roomfs.valid_product(scope.product) || !roomfs.valid_room(scope.session)
		|| !roomfs.valid_room(workspace) || !model.valid_digest(scope.principal)
		|| scope.root == '' || scope.root.contains_u8(0) || !os.is_dir(scope.root)
		|| os.is_link(scope.root) { return error(refused) }
	return DocumentWorker{WorkerScope{...scope, root: os.abs_path(scope.root), workspace: workspace}, check}
}

// Only a read is replayable by a tool runner. Mutations never get
// silently retried after a response is lost.
pub fn (w DocumentWorker) tools() []string {
	return worker_tools.map(document_prefix + it)
}

pub fn (w DocumentWorker) replay_safe(tool string) bool {
	return tool == document_prefix + 'read'
}

fn (w DocumentWorker) bound(q WorkerCheck) bool {
	return q.session == w.scope.session && q.workspace == w.scope.workspace
		&& q.principal == w.scope.principal && q.product == w.scope.product
		&& model.valid_uuid(q.document)
}

fn (w DocumentWorker) allowed(q WorkerCheck, g WorkerGrant, op int, now i64) bool {
	return contracts.document_worker_allowed(roomroles.ranks.index(g.role), op, g.member, g.work,
		g.approved, g.context, w.bound(q), g.epoch, now, g.expires_ms)
}

// One document, one verb, one grant generation. Use the same decision
// at open, transaction start and immediately before commit or delivery.
fn (w DocumentWorker) worker_editor(document string, verb string) !Editor {
	if !model.valid_uuid(document) { return error(refused) }
	op := match verb {
		'read' { 1 }
		'write', 'edit' { 2 }
		'make' { 3 }
		'mention' { 4 }
		else { return error(refused) }
	}
	scope := w.scope
	tool := if verb == 'mention' { 'pi.markdown-documents.document' } else { document_prefix + verb }
	q := WorkerCheck{scope.product, scope.session, scope.workspace, scope.principal, document, tool}
	held := w.check(q)
	if !w.allowed(q, held, op, time.now().unix_milli()) {
		if op == 2 && held.role == 'viewer' && w.allowed(q, held, 1, time.now().unix_milli()) {
			// Only a confirmed reader of an existing document gets a
			// role-specific answer. A denied tool reveals no existence.
			reader := w.worker_editor(document, 'read') or { return error(refused) }
			reader.view() or { return error(refused) }
			return error('you may read ' + document + ' but not write it (pi__things__workspace__ask_elevation asks for Admin for your session or a place above it)')
		}
		return error(refused)
	}
	action := if verb == 'make' { 'create' } else if verb == 'mention' { 'read' } else { verb }
	return open(Scope{scope.root, scope.product, scope.workspace, document, 'agent', scope.principal},
		fn [w, q, held, op, action] (r Check) Grant {
			if r.action != 'read' && r.action != action { return Grant{} }
			same := r.kind == 'agent' && r.principal == q.principal && r.document == q.document
				&& r.session == q.workspace && r.product == q.product
			if !same { return Grant{} }
			g := w.check(q)
			now := time.now().unix_milli()
			ok := contracts.document_worker_held(w.allowed(q, g, op, now), same, g.epoch,
				held.epoch, now, held.expires_ms)
			return Grant{read: ok, allow: ok, epoch: held.epoch, expires_ms: held.expires_ms}
		})!
}

// Bound containers before decoding or counting keys recursively. None
// of the four schemas nests deeper than the edit objects at depth three.
fn worker_arguments(raw string) !map[string]json2.Any {
	if raw.len !in 2 .. 16777217 || !utf8.validate_str(raw) { return error(refused) }
	mut depth := 0
	mut quoted := false
	mut escape := false
	mut containers := 0
	// At most two outer fields and 100 pairs of old/new strings.
	// Bound flat lists and objects as well as nesting before decoding.
	mut separators := 0
	mut strings := 0
	for c in raw {
		if escape {
			escape = false
		} else if c == `"` {
			quoted = !quoted
			if quoted {
				strings++
				if strings > 403 { return error(refused) }
			}
		} else if quoted {
			escape = c == `\\`
		} else if c in [`{`, `[`] {
			depth++
			containers++
			if depth > 3 || containers > 102 { return error(refused) }
		} else if c in [`}`, `]`] {
			depth--
			if depth < 0 { return error(refused) }
		} else if c in [`,`, `:`] {
			separators++
			if separators > 402 { return error(refused) }
		} else if c !in [` `, `\t`, `\n`, `\r`] {
			return error(refused)
		}
	}
	if quoted || depth != 0 { return error(refused) }
	doc := model.parse_json(raw) or { return error(refused) }
	if doc !is map[string]json2.Any || !model.unique_json_keys(raw, doc) { return error(refused) }
	args := doc.as_map()
	for key, value in args {
		if key == 'edits' {
			if value !is []json2.Any { return error(refused) }
		} else if key !in ['workspace', 'document', 'name', 'markdown'] || value !is string {
			return error(refused)
		}
	}
	return args
}

fn worker_edits(args map[string]json2.Any) ![]roomfs.Edit {
	if 'edits' !in args { return []roomfs.Edit{} }
	items := model.field(args, 'edits').as_array()
	if !contracts.document_batch(true, items.len) { return error(refused) }
	mut edits := []roomfs.Edit{cap: items.len}
	for item in items {
		if item !is map[string]json2.Any { return error(refused) }
		pair := item.as_map()
		if pair.len != 2 || model.field(pair, 'old') !is string
			|| model.field(pair, 'new') !is string { return error(refused) }
		old := model.str_field(pair, 'old')
		next := model.str_field(pair, 'new')
		if old == '' || old.len > 6291456 || next.len > 2097152 || !safe(old) || !safe(next)
			|| units(old) > 2097152 || units(next) > 2097152 { return error(refused) }
		edits << roomfs.Edit{old, next}
	}
	return edits
}

// A model can only supply the documented arguments. Replies contain
// the document id, the current Markdown or an empty object, never a
// role, revision, private draft, caret or storage address.
pub fn (w DocumentWorker) execute(tool string, raw string) !string {
	if !tool.starts_with(document_prefix) { return error(refused) }
	verb := tool[document_prefix.len..]
	if verb !in worker_tools { return error(refused) }
	args := worker_arguments(raw)!
	edits := worker_edits(args)!
	if !contracts.document_tool_shape(worker_tools.index(verb) + 1, 'document' in args,
		'name' in args, 'workspace' in args, 'markdown' in args, 'edits' in args, edits.len) {
		return error(refused)
	}
	text := model.str_field(args, 'markdown')
	if verb == 'make' {
		workspace := if 'workspace' in args { model.str_field(args, 'workspace') } else { w.scope.session }
		if workspace != w.scope.workspace { return error(refused) }
		id := rand.uuid_v4()
		editor := w.worker_editor(id, verb)!
		editor.create(model.str_field(args, 'name'), text)!
		return model.encode({'document': json2.Any(id)})
	}
	editor := w.worker_editor(model.str_field(args, 'document'), verb)!
	match verb {
		'read' {
			view := editor.view()!
			return model.encode({'markdown': json2.Any(view.markdown)})
		}
		'write' { editor.write_current(text)! }
		'edit' { editor.apply_edits(edits, true)! }
		else { return error(refused) }
	}
	return '{}'
}

// Reopen on every expansion. Reading and sharing model context are
// independently authorized. Nothing from a previous expansion is cached.
pub fn (w DocumentWorker) mention(document string, bytes int, lines int) !roomfs.DocumentSummary {
	if !contracts.workspace_limits(1, bytes, lines, 0) || bytes < 10 || lines < 2 { return error(refused) }
	editor := w.worker_editor(document, 'mention')!
	mut db, ticket := editor.begin('read')!
	defer { db.close() }
	p := page(db)!
	result := roomfs.document_summary(p.body, bytes, lines)
	editor.finish(db, ticket)!
	return result
}

// Only echo a bounded preview of text the authorized caller supplied.
// Never include any other part of the stored document or an error trace.
fn (w Editor) replacement_error(t Ticket, old string, detail bool, duplicate bool) IError {
	if !w.current(t) { return error(refused) }
	if !detail {
		return if duplicate { error('invalid/textNotUnique') } else { error('invalid/textNotFound') }
	}
	mut preview := old
	if units(old) > 80 {
		mut stop := 0
		mut count := 0
		for stop < old.len {
			width := utf8_char_len(old[stop])
			count += 1 + int(width == 4)
			if count > 80 { break }
			stop += width
		}
		preview = old[..stop] + '…'
	}
	reason := if duplicate { 'is in the text more than once (give more of it)' } else { 'is not in the text' }
	return error("text: a replacement's old text " + reason + ': ' + model.encode(preview))
}
