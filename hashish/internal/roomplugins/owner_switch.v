module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2

// A folder's last established claim survives a malformed manifest. A
// shadowed folder cannot acquire that claim. Mandatory dependencies are
// protected even if the caller explicitly asks to leave neighbors alone.
fn (d PanelView) proposal_for(names []string, on bool, leave bool) ([]string, []Problem) {
	mut plugins := []Plugin{}
	mut states := map[string]State{}
	mut required := []string{}
	for name, i in d.claims {
		row := d.rows[i]
		cur := row.current
		kind := source_kind(cur)
		origin := match kind {
			'required' { 'admin' }
			'free' { 'app' }
			else { 'file' }
		}
		if kind == 'required' { required << name }
		states[name] = State{ name: name, on: kind == 'required' || source_flag(cur, 'on'), source: origin }
		plugins << Plugin{ name: name, requires: row.data.requires }
	}
	mut marked := map[string]bool{}
	for at := 0; at < required.len; at++ {
		name := required[at]
		if name in marked { continue }
		marked[name] = true
		state := states[name] or { continue }
		states[name] = State{ ...state, source: 'required_by' }
		for dep in d.rows[d.claims[name]].data.requires { if dep !in marked { required << dep } }
	}
	return proposal(plugins, states, Plan{ plugins: names, on: on, leave: leave })
}

fn (d PanelView) declined(problems []Problem, extra []string, on bool) json2.Any {
	mut refusals := []json2.Any{}
	for p in problems {
		if p.kind == 'unknown' {
			refusals << json2.Any({
				'kind': json2.Any('unknown')
				'name': p.plugin
				'why':  'no plugin has it'
			})
			continue
		}
		mut row := {
			'kind':   json2.Any(p.kind)
			'plugin': json2.Any(p.plugin)
		}
		if p.kind == 'blocked' {
			row['through'] = json2.Any(model.strings_any(p.through))
			row['reason'] = json2.Any({
				'kind': json2.Any(p.reason)
			})
		} else if i := d.claims[p.plugin] {
			cur := d.rows[i].current
			if p.kind == 'locked' { row['by'] = source_value(cur, 'by') }
			if p.kind == 'required' { row['why'] = source_value(cur, 'why') }
		}
		refusals << json2.Any(row)
	}
	if extra.len > 0 {
		refusals << json2.Any({
			'kind': json2.Any('also')
			'on':   model.strings_any(if on { extra } else { []string{} })
			'off':  model.strings_any(if on { []string{} } else { extra })
		})
	}
	return {
		'kind':     json2.Any('refused')
		'refusals': refusals
	}
}

fn owner_switch_words(reply json2.Any, names []string, on bool) json2.Any {
	mut lines := []string{}
	for why in source_list(reply, 'refusals') {
		if source_kind(why) != 'also' {
			lines << switch_problem(why)
			continue
		}
		named := names.join(', ')
		extra := control_lines(why, if on { 'on' } else { 'off' })
		action := if on { ' needs ' } else { ' is needed by ' }
		lines << named + action + extra.join(', ') + ': name them too (add ' + extra.join(' ') + ' to the command), or switch ' + named + ' alone (add --only to the command)'
	}
	for change in source_list(reply, 'switched') {
		name := source_text(change, 'plugin')
		mut line := name + '  ' + if source_flag(change, 'on') { 'on' } else { 'off' }
		for state in source_list(reply, 'states') {
			if source_text(state, 'plugin') != name { continue }
			word := owner_state_words(source_text(state, 'state'))
			if word != '' { line += '  ' + word }
		}
		lines << line
	}
	record := source_value(reply, 'record')
	if record !is json2.Null {
		if result := apply_lines(record, 'pi-roam restart', map[string]string{}) {
			lines << result.lines
		}
	}
	if source_kind(reply) == 'owed' {
		lines << 'not delivered everywhere yet: ' + source_text(reply, 'why') + ' (Apply, or the same switch again)'
	}
	return {
		'ok':    json2.Any(source_kind(reply) == 'delivered')
		'lines': model.strings_any(lines)
	}
}

fn invalid_owner_switch(command bool) !json2.Any {
	if !command { return error(owner_invalid) }
	return {
		'ok':    json2.Any(false)
		'lines': model.strings_any(['pi-roam: not a switch: expected plugin names and an on or off value'])
	}
}

fn (mut h PanelHub) switch_now(args json2.Any, command bool) !json2.Any {
	fields := args.as_map()
	names := source_names(source_value(args, 'plugins')) or { return invalid_owner_switch(command)! }
	leave := source_text(args, 'others') == 'leave'
	if names.len == 0 || fields.keys().any(it !in ['plugins', 'on', 'others']) || source_value(args, 'on') !is bool
		|| ('others' in fields && !leave) {
		return invalid_owner_switch(command)!
	}
	on := source_flag(args, 'on')
	expected := h.view.revision
	extra, problems := h.view.proposal_for(names, on, leave)
	mut reply := h.view.declined(problems, extra, on)
	if contracts.panel_switch(h.live(), expected, h.view.revision, names.len, problems.len, extra.len, leave) {
		mut payload := fields.clone()
		payload['revision'] = json2.Any(expected)
		answer := source_body(h.exchange('switch', model.encode(payload))!) or {
			h.stop()
			return error(owner_unavailable)
		}
		h.refresh() or {
			h.stop()
			return error(owner_unavailable)
		}
		reply = h.view.verify_answer(answer, names, on) or {
			h.stop()
			return error(owner_unavailable)
		}
	} else if problems.len == 0 && extra.len == 0 {
		return error(owner_unavailable)
	}
	return if command { owner_switch_words(reply, names, on) } else { reply }
}

fn (d PanelView) verify_answer(answer json2.Any, names []string, on bool) !json2.Any {
	kind := source_kind(answer)
	if kind == 'refused' && source_list(answer, 'refusals').len > 0 { return answer }
	changes := source_list(answer, 'switched')
	if kind !in ['delivered', 'owed'] || changes.len != names.len {
		return error(owner_unavailable)
	}
	mut states := []json2.Any{}
	mut seen := map[string]bool{}
	for change in changes {
		name := source_text(change, 'plugin')
		if name !in names || name in seen || source_value(change, 'on') !is bool || source_flag(change, 'on') != on {
			return error(owner_unavailable)
		}
		seen[name] = true
		if at := d.claims[name] {
			current := d.rows[at]
			if kind == 'delivered' && current.data.verdict == 'chosen' && current.data.disabled == on {
				return error(owner_unavailable)
			}
			states << json2.Any({
				'plugin': json2.Any(name)
				'state':  d.report.rows[at].kind
			})
		}
	}
	mut result := answer.as_map().clone()
	result['states'] = json2.Any(states)
	return result
}
