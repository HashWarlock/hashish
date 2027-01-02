module roomplugins

import hashish.internal.model
import json2

// Resolve a public command to a controller call. Only the internal loop
// may submit a change, supply a catalog snapshot or settle a work ID.
fn (s &PublicationHost) command(name string, args json2.Any) !(string, string) {
	mut fields := args.as_map().clone()
	match name {
		'plugin-install' {
			kind := source_kind(args)
			if kind !in ['source', 'ticket'] { return error(source_invalid) }
			fields.delete('kind')
			return if kind == 'source' { 'add' } else { 'install' }, model.encode(fields)
		}
		'plugin-look-up' { return 'lookUp', model.encode(fields) }
		'plugin-cancel' { return 'cancel', model.encode(fields) }
		'plugin-remove', 'plugin-retry', 'plugin-update' {
			if name == 'plugin-update' && fields.len == 0 { return 'update', '{}' }
			if fields.keys().any(it !in ['source', 'base']) || !source_safe_text(source_key(args))
				|| ('base' in fields && !source_safe_text(source_text(args, 'base'))) {
				return error(source_invalid)
			}
			key, _ := s.identity(source_key(args), source_text(args, 'base'))!
			method := match name {
				'plugin-remove' { 'removeSource' }
				'plugin-retry' { 'retrySource' }
				else { 'update' }
			}
			return method, model.encode({
				'source': json2.Any(key)
			})
		}
		'plugin-check-updates' { return 'checkUpdates', model.encode(fields) }
		'plugin-sources' { return 'list', model.encode(fields) }
		else { return name, model.encode(fields) }
	}
}

fn publication_answer(name string, text string) !string {
	if name in ['plugin-install', 'plugin-remove', 'plugin-retry', 'plugin-update'] {
		answer := source_body(text)!
		lines := source_answer(answer, 'pi-roam restart')!
		mut data := answer.as_map().clone()
		data['lines'] = json2.Any(model.strings_any(lines.lines))
		data['failed'] = json2.Any(lines.failed)
		return model.encode(data)
	}
	if name in ['plugin-check-updates', 'plugin-sources'] {
		rows := model.parse_json(text)!
		lines := source_listing_lines(json2.Any({
			'rows': rows
		}))!
		return model.encode({
			'v':       json2.Any(1)
			'sources': rows
			'lines':   json2.Any(model.strings_any(lines))
		})
	}
	return text
}

fn (mut s PublicationHost) dispatch(task i64) !string {
	for {
		work := s.control.pull() or { return error(publication_unavailable) }
		if !s.authorized() { return error(publication_unavailable) }
		if work.kind == 'discard' { continue }
		if work.kind == 'answer' {
			if work.task != task { return error(publication_unavailable) }
			return work.body
		}
		if work.kind == 'invalid' { return error(publication_changed) }
		body := model.parse_json(work.body)!
		reply := match work.kind {
			'request' { s.request(body) }
			'stage' { s.stage(body) }
			'check' { s.check_package(body.str()) }
			'submit' { s.publish_batch(body)! }
			'switch' { s.change_switches(source_value(body, 'request'), true)! }
			else { return error(publication_unavailable) }
		}
		s.control.settle(work.id, model.encode(reply))!
	}
	return error(publication_unavailable)
}

// Each call runs to a terminal answer or shuts down on an uncertain
// outcome. A caller may reopen and inspect but never replay a lost submit.
pub fn (host SourceHost) call(name string, text string) !string {
	args := source_body(text)!
	mut s := host.host
	s.gate.lock()
	defer { s.gate.unlock() }
	s.refresh() or {
		s.stop()
		return error(publication_unavailable)
	}
	if name == 'switch' {
		result := s.change_switches(args, false) or { return error(publication_unavailable) }
		if !s.authorized() {
			s.stop()
			return error(publication_unavailable)
		}
		return model.encode(result)
	}
	method, payload := s.command(name, args) or { return error(source_invalid) }
	task := s.control.call(method, payload) or { return error(publication_unavailable) }
	response := s.dispatch(task) or {
		s.stop()
		return error(publication_unavailable)
	}
	if !s.authorized() {
		s.stop()
		return error(publication_unavailable)
	}
	return publication_answer(name, response)!
}
