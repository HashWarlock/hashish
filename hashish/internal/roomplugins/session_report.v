module roomplugins

import json2

// The host holds the session and worker identity. A worker supplies only
// an observation, never identity, settings or removal authority.
pub fn (notice DeploymentNotice) report_session(input string) !WorkReply {
	return notice.report_session_if(input, fn () bool { return true })
}

// A deployment with a second worker registry may veto a write on either
// side of the update. The lookup must be read-only and non-reentrant.
pub fn (notice DeploymentNotice) report_session_if(input string, current_worker fn () bool) !WorkReply {
	data := source_body(input)!
	parsed := parse_session_report(data)!
	return notice.commit_report(parsed, data, current_worker)
}

fn parse_session_report(data json2.Any) !WorkReport {
	fields := ['run', 'busy', 'conversations', 'lastMessageAt', 'answeredAt', 'wakeAt', 'active']
	kind := source_kind(data)
	whole := kind == 'whole'
	if (whole && !profile_keys(data, ['kind', 'seq'], fields)) || (!whole && (kind != 'changes'
		|| !profile_keys(data, ['kind', 'seq'], ['ended', 'run', 'busy', 'conversations',
			'lastMessageAt', 'answeredAt', 'wakeAt', 'active']))) {
		return error(owner_invalid)
	}
	row := data.as_map()
	if whole && !fields.all(it in row) { return error(owner_invalid) }
	for k in ['seq', 'lastMessageAt', 'answeredAt', 'busy'] {
		if k in row && !source_uint(source_value(data, k)) { return error(owner_invalid) }
	}
	for k in ['ended', 'conversations'] {
		if k in row && source_value(data, k) !is []json2.Any { return error(owner_invalid) }
	}
	seq := source_value(data, 'seq').i64()
	run := source_value(data, 'run')
	count := source_value(data, 'busy').i64()
	active := source_value(data, 'active')
	wake := source_value(data, 'wakeAt')
	if seq == 0 || count > 2147483647 || ('run' in row && !profile_run(run))
		|| ('active' in row && active !is bool) || ('wakeAt' in row && wake !is json2.Null && !source_uint(wake)) {
		return error(owner_invalid)
	}
	return WorkReport{
		whole:           whole
		seq:             seq
		run:             source_kind(run)
		busy:            if 'busy' in row { ?int(int(count)) } else { none }
		active:          if 'active' in row { ?bool(active.bool()) } else { none }
		wake_at:         if 'wakeAt' in row { ?i64(wake.i64()) } else { none }
		last_message_at: source_value(data, 'lastMessageAt').i64()
		answered_at:     source_value(data, 'answeredAt').i64()
	}
}
