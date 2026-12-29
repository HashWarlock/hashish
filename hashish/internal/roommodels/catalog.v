module roommodels

import encoding.utf8
import hashish.internal.model
import hashish.internal.roomsearch
import json2

struct Index {
	providers []Provider
	grants    map[string]string
	rows      map[string]map[string]Descriptor
	binding   string
}

fn (w Worker) current(index Index) bool {
	for provider, grant in index.grants {
		if w.host.grant(provider) != grant { return false }
	}
	return true
}

fn (w Worker) catalog() !Index {
	accounts := w.host.catalog() or { return error('no-models') }
	if accounts.len > 1024 { return error(unavailable) }
	mut providers := []Provider{}
	mut grants := map[string]string{}
	mut rows := map[string]map[string]Descriptor{}
	mut left := 32768
	for account in accounts {
		id := account.provider
		if !label(id) || id in grants { return error(unavailable) }
		grant := w.host.grant(id)
		if grant == '' { continue }
		if grant.len > 256 || account.models.len > left || account.name.len > 1024
			|| account.provider_name.len > 1024 || !utf8.validate_str(account.name)
			|| !utf8.validate_str(account.provider_name) {
			return error(unavailable)
		}
		left -= account.models.len
		mut by_id := map[string]Descriptor{}
		for d in account.models {
			if d.kind !in ['classifier', 'image', 'chat'] { continue }
			if !model.valid_model_id(d.model) || d.model in by_id || d.name.len > 1024
				|| !utf8.validate_str(d.name) || d.input.len !in 1 .. 3 || d.output.len > 2
				|| d.input.any(it !in ['text', 'image']) || d.output.any(it !in ['text', 'image']) {
				return error(unavailable)
			}
			by_id[d.model] = d
		}
		if by_id.len == 0 { continue }
		providers << Provider{ ...account, models: by_id.values() }
		rows[id] = by_id
		grants[id] = grant
	}
	binding := model.sha(json2.encode(providers) + '\x00' + json2.encode(grants))
	index := Index{providers, grants, rows, binding}
	if !w.current(index) { return error(unavailable) }
	return index
}

fn (d Descriptor) value() json2.Any {
	mut row := {
		'model': json2.Any(d.model)
		'name':  json2.Any(d.name)
		'type':  json2.Any(d.kind)
		'input': json2.Any(model.strings_any(d.input))
	}
	if d.output.len > 0 { row['output'] = model.strings_any(d.output) }
	return row
}

fn (w Worker) list(index Index, kind string, query string) !json2.Any {
	mut groups := []roomsearch.PickerAccount{}
	for p in index.providers {
		mut models := []roomsearch.PickerRow{}
		for d in p.models {
			if d.kind == kind { models << roomsearch.PickerRow{ model: d.model, name: d.name } }
		}
		if models.len > 0 {
			groups << roomsearch.PickerAccount{p.provider, p.name, p.provider_name, models}
		}
	}
	picker := roomsearch.model_picker(groups, w.host.grant)!
	mut out := []json2.Any{}
	for group in picker.filtered(query)! {
		mut models := []json2.Any{}
		for item in group.models {
			d := index.rows[group.provider][item.model] or { return error(unavailable) }
			models << d.value()
		}
		out << json2.Any({
			'provider':     json2.Any(group.provider)
			'name':         group.name
			'providerName': group.provider_name
			'models':       models
		})
	}
	return out
}
