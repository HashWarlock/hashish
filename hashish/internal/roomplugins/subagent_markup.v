module roomplugins

import encoding.html
import strings

fn agent_summary(title string, counts AgentCounts, single bool) string {
	name := html.escape(title)
	working := counts.running > 0
	state := if working { 'running' } else { 'resting' }
	mut words := []string{}
	if !single || working || counts.failed > 0 {
		words << if working { '${counts.running} running' } else { counts.total().str() }
		if counts.failed > 0 { words << '${counts.failed} failed' }
	}
	label := if words.len > 0 { name + ': ' + words.join(', ') } else { name }
	mut text := '<span>${name}</span>'
	for i, word in words {
		key := if i == 1 { 'failed' } else if working { 'running' } else { 'all' }
		text += '<span data-subagents-count="${key}">${word}</span>'
	}
	mark := if working { ' data-working' } else { '' }
	return '<div data-subagents-bar><button type="button" aria-label="${label}" aria-haspopup="dialog" data-subagents-summary data-subagents-summary-state="${state}"><i aria-hidden="true"${mark}></i>${text}</button></div>'
}

fn agent_commands(rows []AgentLine) string {
	mut out := strings.new_builder(320)
	for row in rows {
		hint := if row.state == 'busy' { '<small>Working</small>' } else { '' }
		name := html.escape(row.target.name)
		out.write_string('<button type="button" data-command-row="${name}" data-open="${row.target.conversation}"><span>${name}</span>${hint}</button>')
	}
	return out.str()
}

fn agent_elapsed(now i64, from i64) string {
	if now <= from { return '0s' }
	s := (now - from) / 1000
	if s < 60 { return '${s}s' }
	if s < 3600 { return '${s / 60}m ${s % 60:02d}s' }
	return '${s / 3600}h ${s / 60 % 60:02d}m'
}

fn (r AgentLine) when(now i64) string {
	if r.group == 2 && !r.target.archived {
		mark := '<i data-working aria-label="Working"></i>'
		if r.start < 0 { return mark }
		return mark + '<span data-subagents-elapsed data-start="${r.start}">${agent_elapsed(now, r.start)}</span>'
	}
	if r.at == 0 { return '' }
	s := (now - r.at) / 1000
	ago := if s < 60 { 'now' } else if s < 3600 { '${s / 60}m ago' } else if s < 86400 {
		'${s / 3600}h ago'
	} else { '${s / 86400}d ago' }
	return '<span data-time="${r.at}">${ago}</span>'
}

fn (r AgentLine) html(may bool, pending bool, now i64) string {
	name := html.escape(r.target.name)
	key := r.target.conversation
	mut out := strings.new_builder(400)
	out.write_string('<li data-subagents-row="${name}" data-conversation="${key}"')
	if !r.target.archived { out.write_string(' data-subagents-state="${r.state}"') }
	out.write_string('><button data-open="${key}" type="button"><span>${name}</span>')
	if r.forked && !r.target.archived {
		out.write_string('<i aria-label="Forked from the main conversation" title="Forked from the main conversation"></i>')
	}
	if r.model != '' { out.write_string('<small>${html.escape(r.model)}</small>') }
	out.write_string(r.when(now))
	if r.reason != '' && !r.target.archived {
		out.write_string('<small data-failure>${html.escape(r.reason)}</small>')
	}
	out.write_string('</button>')
	if may {
		action := if r.target.archived { 'restore' } else { 'archive' }
		title := action.capitalize()
		out.write_string('<button type="button" data-subagents-${action}="${name}" aria-disabled="${pending}" aria-label="${title} ${name}"><span aria-hidden="true">${title}</span></button>')
	}
	out.write_string('</li>')
	return out.str()
}

fn (v &AgentVisit) list_html(d SubagentDisplay, rows []AgentLine, hidden []AgentLine,
	may bool, bulk bool, now i64) string {
	pending := v.order.len > 0
	mut out := strings.new_builder(1200)
	out.write_string('<section data-subagents-list tabindex="-1" role="dialog" aria-label="Subagents" aria-busy="${pending}"><h2>Subagents</h2>')
	if v.counts.total() > 8 || d.query != '' {
		out.write_string('<input data-subagents-filter type="search" aria-label="Filter by name" placeholder="Filter by name" value="${html.escape(d.query)}">')
	}
	out.write_string('<div data-subagents-rows>')
	mut groups := [][]AgentLine{len: 3}
	for r in rows { groups[r.group - 1] << r }
	for i, group in groups {
		if group.len == 0 { continue }
		id := ['failed', 'running', 'done'][i]
		title := id.capitalize()
		out.write_string('<div data-subagents-group="${id}" role="group" aria-label="${title}">')
		if group.len != rows.len || (i == 2 && bulk) {
			out.write_string('<header><span>${title}</span>')
			if i == 2 && bulk {
				out.write_string('<button type="button" data-subagents-archive-done aria-disabled="${pending}">Archive all</button>')
			}
			out.write_string('</header>')
		}
		out.write_string('<ul>')
		for row in group { out.write_string(row.html(may, pending, now)) }
		out.write_string('</ul></div>')
	}
	out.write_string('<button type="button" data-subagents-archived-fold aria-expanded="${d.expanded}">Archived</button>')
	if d.expanded {
		if hidden.len == 0 {
			out.write_string('<p>No archived subagents</p>')
		} else {
			out.write_string('<ul data-subagents-archived>')
			for row in hidden { out.write_string(row.html(may, pending, now)) }
			out.write_string('</ul>')
		}
	}
	out.write_string('</div>')
	if v.problem != '' { out.write_string('<p role="alert">${html.escape(v.problem)}</p>') }
	out.write_string('</section>')
	return out.str()
}
