module durable

// A review is a structured, drawn input in the document's own namespace.
// Rebuild the model blocks from the immutable quotes on both admission and
// recovery. Neither the editor's private offsets nor its user ID are stored.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { board_sender, digest, encode, field, parse_json, str_field, valid_digest, valid_uuid }
import hashish.internal.roomfs
import hashish.internal.security
import json2

const review_entry_kind = 'pi.markdown-documents.comments'

fn review_field(value json2.Any, limit int) !string {
	if value !is string || !drawn_name(value,limit) || !security.outcome_matches('noCredentials',
		json2.Any(json2.null), value) { return error(turn_invalid) }
	return value.str()
}

fn review_projection(request string, author string, data map[string]json2.Any) !map[string]json2.Any {
	document := str_field(data,'document')
	name := review_field(field(data,'name'),800)!
	if data.len != 3 || name.trim_space() == '' || name.len_utf8() > 200
		|| name.bytes().any(it < 32) || !valid_uuid(document) { return error(turn_invalid) }
	raw := field(data,'comments')
	if raw !is []json2.Any || !contracts.document_batch(false,raw.as_array().len) {
		return error(turn_invalid)
	}
	mut comments := []roomfs.Quoted{}
	mut anchored := true
	for item in raw.as_array() {
		if item !is map[string]json2.Any { return error(turn_invalid) }
		row := item.as_map()
		quote := review_field(field(row,'quote'),6003)!
		text := review_field(field(row,'text'),16000)!
		deleted := 'deleted' in row
		if row.len != 2 + int(deleted) || text.trim_space() == '' || text.len_utf8() > 4000
			|| (deleted && (field(row,'deleted') !is bool
				|| !field(row,'deleted').bool())) { return error(turn_invalid) }
		anchored = anchored && deleted == (quote == '')
		width := compaction_units(quote)
		if width > 2000 && (width != 2001 || !quote.ends_with('…')) { return error(turn_invalid) }
		comments << roomfs.Quoted{ text: text, quote: quote, deleted: deleted }
	}
	xml := roomfs.comments_text(document,name,comments)
	scoped := request.starts_with(document + ':') && valid_uuid(request[37..])
	if !contracts.review_input(comments.len,xml.len_utf8(),anchored,valid_digest(author),scoped)
		|| !security.outcome_matches('noCredentials',json2.Any(json2.null),xml) { return error(turn_invalid) }
	return {
		'type':    json2.Any('input')
		'entry':   {
			'kind': json2.Any(review_entry_kind)
			'data': {
				'harness': json2.Any('drawn')
				'author':  { 'kind': json2.Any('person'), 'person': author, 'name': 'Contributor' }
				'drawn':   data
			}
		}
		'content': [json2.Any({
			'type': json2.Any('text')
			'text': board_sender(author,'Contributor')
		}),json2.Any({
			'type': json2.Any('text')
			'text': xml
		})]
		'onAbort': 'keep'
	}
}

// Capture a single authorized snapshot before waiting for the worker. Store
// only the display data. Re-derive the model text from these exact bytes.
pub fn freeze_review(document string, request string, author string, name string, notes []roomfs.Quoted) !string {
	if !contracts.document_batch(false,notes.len) { return error(turn_invalid) }
	mut rows := []json2.Any{}
	for note in notes {
		mut row := {'quote':json2.Any(note.quote),'text':note.text}
		if note.deleted { row['deleted'] = true }
		rows << json2.Any(row)
	}
	data := {'document':json2.Any(document),'name':name,'comments':rows}
	review_projection(document + ':' + request,author,data)!
	return encode(data)
}

pub fn (s TurnSession) submit_document(root string, product string, session string, request string,
	author string, frozen string, guard fn () bool) ! {
	if !s.review_target(root,product,session) || frozen.len > jsonl_max_line_bytes || !utf8.validate_str(frozen) {
		return error(turn_invalid)
	}
	members := jsonl_members(frozen,false)!
	raw := parse_json(frozen)!
	mut budget := JsonlBudget{values:256}
	if raw !is map[string]json2.Any || !budget.accepts(raw,0) || budget.members != members || encode(raw) != frozen {
		return error(turn_invalid)
	}
	draft := json2.Any(review_projection(request,author,raw.as_map())!)
	s.admit_payload('input',request,digest(draft),'followUp','',guard,draft)!
}

// The caller also has to prove ownership of the receipt in the document
// store. A queued input has no transcript entry until its turn is placed.
pub fn (s TurnSession) placed_review(root string, product string, session string, request string,
	author string, guard fn () bool) !json2.Any {
	if !s.review_target(root,product,session) { return error(turn_invalid) }
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || !r.bindings.allowed() || !guard() { return error(turn_invalid) }
	for item in r.state.requests {
		if item.key != request || !item.drawn || item.entry < 1 { continue }
		entry := r.store.owner.projection.memory.state.entries[item.entry] or { return error(turn_invalid) }
		if str_field(entry.as_map(),'kind') != review_entry_kind { return error(turn_invalid) }
		data := query_object(entry.as_map(),'data')!
		if str_field(query_object(data,'author')!,'person') != author { return error(turn_invalid) }
		return tail_snapshot(entry)
	}
	return error(turn_invalid)
}
