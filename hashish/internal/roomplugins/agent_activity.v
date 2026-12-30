module roomplugins

import encoding.html
import hashish.internal.model

// One activity for a single approved control call. Hosts supply a unique
// DOM key and bind the open-plugins button to their own authorized route.
// No arguments, supervisor paths or raw adapter errors reach the markup.
pub fn control_activity(key string, tool string, result ControlResult) !string {
	if !model.plan_id(key) || tool !in [control_prefix + 'apply', control_prefix + 'restart'] {
		return error(agent_control_invalid)
	}
	restart := tool == control_prefix + 'restart'
	title := if restart { 'The server' } else { 'Plugin changes' }
	mut state := 'Failed'
	mut status := result.status
	match result.status {
		'ok' {
			answer := source_body(result.body)!
			if restart {
				if answer.as_map().len != 1 || !source_flag(answer, 'restarted') {
					return error(agent_control_invalid)
				}
				state = 'Restarted'
			} else if source_kind(answer) == 'replaced' {
				state = 'Check the rollout record'
			} else {
				if source_kind(answer) != 'applied' { return error(agent_control_invalid) }
				record := source_value(answer, 'record')
				detail := apply_lines(record, control_prefix + 'restart', map[string]string{})!
				if detail.failed || !source_uint(source_value(record, 'seq')) || source_value(record,
					'seq').i64() == 0 {
					return error(agent_control_invalid)
				}
				state = 'Applied'
			}
			status = 'done'
		}
		'waiting' {
			state = 'Working on it'
			status = 'running'
		}
		'interrupted' { state = 'Interrupted' }
		'error' {}
		else { return error(agent_control_invalid) }
	}
	id := 'vroom-activity-' + key
	icon := if restart {
		'<path d="M4 10a8 8 0 1 1 2 8M4 4v6h6"/>'
	} else {
		'<path d="M12 3l10 5-10 5L2 8zm-10 10 10 5 10-5M2 17l10 5 10-5"/>'
	}
	return '<section class="vroom-control">' +
		'<article data-control-item="${html.escape(tool)}" data-status="${status}">' +
		'<svg aria-hidden="true" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round">' +
		icon + '</svg><strong>${title}</strong><span role="status">${state}</span>' +
		'<button data-open-plugins type="button" aria-label="Open Plugins">Plugins</button></article>' +
		'<details><summary data-transcript-activity>Activity</summary>' +
		'<div data-transcript-steps><div data-transcript-step="codemode" data-status="${status}">' +
		'<button type="button" popovertarget="${id}">Script details</button>' +
		'<aside id="${id}" popover data-transcript-script><strong>${title}</strong>' +
		'<span data-transcript-script-calls>1 call</span><p>${state}</p>' +
		'<button type="button" popovertarget="${id}" popovertargetaction="hide">Close</button>' +
		'</aside></div></div></details></section>'
}
