module durable

import hashish.internal.model { field, str_field }
import json2

// Prompt templates and summary marker from Pi Durable, compaction.ts at 24110871.
// Copyright (c) 2026 Earendil Inc. (MIT, see docs/vroom/PI-LICENSE).
const summary_prefix_text = 'The conversation history before this point was compacted into the following summary:\n\n<summary>\n'
const summary_suffix_text = '\n</summary>'
const summary_system_prompt = 'You are a context summarization assistant. Your task is to read a conversation between a user and an AI assistant, then produce a structured summary following the exact format specified.

Do NOT continue the conversation. Do NOT respond to any questions in the conversation. ONLY output the structured summary.'
const summary_instructions = 'The messages above are a conversation to summarize. Create a structured context checkpoint summary that another LLM will use to continue the work. If the conversation starts with an earlier summary, preserve its information and fold the newer messages into it.

Use this EXACT format:
\n' +
	'## Goal
[What is the user trying to accomplish? Can be multiple items if the session covers different tasks.]
\n' +
	'## Constraints & Preferences
- [Any constraints, preferences, or requirements mentioned by user]
- [Or "(none)" if none were mentioned]
\n' +
	'## Progress\n' +
	'### Done
- [x] [Completed tasks/changes]
\n' +
	'### In Progress
- [ ] [Current work]
\n' +
	'### Blocked
- [Issues preventing progress, if any]
\n' +
	'## Key Decisions
- **[Decision]**: [Brief rationale]
\n' +
	'## Next Steps
1. [Ordered list of what should happen next]
\n' +
	'## Critical Context
- [Any data, examples, or references needed to continue]
- [Or "(none)" if not applicable]

Keep each section concise. Preserve exact file paths, function names, and error messages.'

// The caller authorizes and revalidates the reviewed plan. Keep untrusted
// transcript bytes separate from the instructions even when a message
// contains literal opening or closing conversation tags.
pub fn summary_source(plan map[string]json2.Any, focus string) !map[string]json2.Any {
	if focus != '' && (!text_ok(focus, 256, false) || focus.contains('\u0085')
		|| focus.contains('\u2028') || focus.contains('\u2029')) {
		return error('Expected a single line of focus text up to 256 UTF-8 bytes without credentials')
	}
	previous := number(field(plan, 'previousThrough'))!
	through := number(field(plan, 'through'))!
	total := number(field(plan, 'total'))!
	raw_entries := field(plan, 'entries')
	if raw_entries !is []json2.Any { return error('Expected Vroom summary entries') }
	entries := raw_entries.as_array()
	if through <= previous || through >= total
		|| entries.len != through - previous || entries.len > summary_page_size {
		return error('Expected a nonempty reviewed Vroom summary prefix and a retained tail')
	}
	prior := str_field(plan, 'previousSummary')
	if field(plan, 'previousSummary') !is string || (previous == 0 && prior != '')
		|| (previous > 0 && !text_ok(prior, 1024, true)) {
		return error('Invalid previous Vroom summary')
	}
	mut messages := []json2.Any{cap: entries.len + 1}
	if previous > 0 {
		messages << summary_model_message('user', summary_prefix_text + prior + summary_suffix_text)
	}
	for i, item in entries {
		if item !is map[string]json2.Any { return error('Expected a Vroom summary entry') }
		row := item.as_map()
		if number(field(row, 'id'))! != previous + i + 1 {
			return error('Inconsistent Vroom summary sequence')
		}
		role := str_field(row, 'role')
		text := str_field(row, 'message')
		if role !in ['user', 'assistant'] || !text_ok(text, 4096, true) {
			return error('Invalid Vroom summary message')
		}
		messages << summary_model_message(role, text)
	}
	extra := if focus == '' { '' } else { '\n\nAdditional focus: ' + focus }
	return {
		'system':       json2.Any(summary_system_prompt)
		'transcript':   compaction_serialize_conversation(messages)!
		'instructions': summary_instructions + extra
	}
}
