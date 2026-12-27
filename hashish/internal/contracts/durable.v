module contracts

// A new conversation starts at revision zero. An archived conversation
// can only be restored. Do not strand work when archiving or resetting.
pub fn durable_transition(action string, revision int, archived bool, busy bool) bool
	ensures
		result == ((revision == 0 && (action == 'create' || action == 'fork'))
			|| (revision > 0 && archived && action == 'restore')
			|| (revision > 0 && !archived && ((!busy && (action == 'reset' || action == 'archive' || action == 'compact'))
				|| action == 'message' || action == 'rename' || action == 'pin' || action == 'unpin'
				|| action == 'put_file' || action == 'move_file' || action == 'remove_file'
				|| action == 'edit_file' || action == 'comment_file' || action == 'set_provider' || action == 'set_compaction' || action == 'tool_search' || action == 'clear_tools'
				|| action == 'submit' || action == 'generate' || action == 'release' || action == 'abort')))
{
	if revision == 0 { return action == 'create' || action == 'fork' }
	if revision < 0 { return false }
	if archived { return action == 'restore' }
	if action == 'reset' || action == 'archive' || action == 'compact' { return !busy }
	return action == 'message' || action == 'rename' || action == 'pin' || action == 'unpin'
		|| action == 'put_file' || action == 'move_file' || action == 'remove_file'
		|| action == 'edit_file' || action == 'comment_file' || action == 'set_provider' || action == 'set_compaction' || action == 'tool_search' || action == 'clear_tools'
		|| action == 'submit' || action == 'generate' || action == 'release' || action == 'abort'
}

// A review or exact edit must address a saved Markdown file at the
// requested digest. The enclosing room revision is checked separately.
pub fn durable_document(action string, markdown bool, matches bool, count int) bool
	ensures
		result == (markdown && matches && count > 0
			&& ((action == 'comment_file' && count <= 50)
				|| (action == 'edit_file' && count <= 100)))
{
	if !markdown || !matches || count < 1 { return false }
	if action == 'edit_file' { return count <= 100 }
	return action == 'comment_file' && count <= 50
}

// Updating an existing file does not consume another slot. A move must
// preserve the number of files and never overwrite an existing destination.
pub fn durable_file_edit(action string, count int, exists bool, occupied bool) bool
	ensures
		result == (count >= 0 && count <= 64 && (!exists || count > 0)
			&& ((action == 'put_file' && (exists || count < 64))
				|| (action == 'move_file' && exists && !occupied)
				|| (action == 'remove_file' && exists)))
{
	if count < 0 || count > 64 || (exists && count == 0) { return false }
	if action == 'put_file' { return exists || count < 64 }
	return exists && (action == 'remove_file' || (action == 'move_file' && !occupied))
}

pub fn durable_file_version(version int, snapshot int, bytes int) bool
	ensures
		result == (version > 0 && version <= snapshot && bytes > 0 && bytes <= 4096)
{
	return version >= 1 && version <= snapshot && bytes >= 1 && bytes <= 4096
}

// Return 0 to deny, 1 to start an attempt, 2 to durably mark an interrupted
// task failed, or 3 to return its existing outcome without another invocation.
pub fn durable_claim(status string, owner bool, expired bool, attempts int) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (owner && attempts >= 0 && attempts < 3
			&& (status == 'pending' || (status == 'running' && expired)))
		(result == 2) == (owner && attempts >= 3
			&& (status == 'pending' || (status == 'running' && expired)))
		(result == 3) == (owner && (status == 'completed' || status == 'failed' || status == 'aborted'))
{
	if !owner { return 0 }
	if status == 'completed' || status == 'failed' || status == 'aborted' { return 3 }
	if attempts < 0 || (status != 'pending' && !(status == 'running' && expired)) { return 0 }
	if attempts >= 3 { return 2 }
	return 1
}

// Stale workers cannot publish into a new attempt even if the user is the same.
pub fn durable_settle(owner bool, running bool, matching_lease bool, before_deadline bool) bool
	ensures
		result == (owner && running && matching_lease && before_deadline)
{
	return owner && running && matching_lease && before_deadline
}

pub fn durable_retry(retryable bool, attempts int) bool
	ensures
		result == (retryable && attempts > 0 && attempts < 3)
{
	return retryable && attempts >= 1 && attempts <= 2
}

// Legacy context checks have no kind. A provider result may settle only
// a generation task. Context evidence never becomes assistant text.
pub fn durable_completion(kind string, action string) bool
	ensures
		result == ((kind == '' && action == 'complete')
			|| (kind == 'generation' && action == 'respond'))
{
	if action == 'respond' { return kind == 'generation' }
	return action == 'complete' && kind == ''
}

// The same live lease is checked for every update. An accepted prefix
// cannot be rewritten by a later update or a different model.
pub fn durable_progress(generation bool, same_model bool, prefix bool, previous int, size int,
	final_reply bool) bool
	ensures
		result == (generation && same_model && prefix && previous >= 0 && size > 0
			&& size <= 4096 && (size > previous || (final_reply && size == previous)))
{
	if !generation || !same_model || !prefix || previous < 0 || size < 1 || size > 4096 {
		return false
	}
	if final_reply { return size >= previous }
	return size > previous
}

pub fn durable_usage(input_tokens int, output_tokens int) bool
	ensures
		result == (input_tokens >= 0 && input_tokens <= 10000000
			&& output_tokens >= 0 && output_tokens <= 10000000)
{
	if input_tokens < 0 || output_tokens < 0 { return false }
	return input_tokens <= 10000000 && output_tokens <= 10000000
}

// Provider calls are allowed a longer response window than local checks.
pub fn durable_lease(generation bool) int
	ensures
		(generation && result == 90000) || (!generation && result == 30000)
{
	if generation { return 90000 }
	return 30000
}

// Reject corrupt or overflowing counters before recording a response.
pub fn durable_counter(total i64, delta i64) i64
	ensures
		(result == -1) == (total < 0 || delta < 0 || total > 9223372036854775807 - delta)
		result == -1 || (result >= total && result >= delta && result == total + delta)
{
	if total < 0 || delta < 0 || total > 9223372036854775807 - delta { return -1 }
	return total + delta
}

// Counters written by an older client may have no model breakdown.
// Reject a corrupt or inconsistent pair instead of reporting negative use.
pub fn durable_remainder(total i64, attributed i64) i64
	ensures
		(result == -1) == (total < 0 || attributed < 0 || attributed > total)
		result == -1 || (result >= 0 && result <= total && result + attributed == total)
{
	if total < 0 || attributed < 0 || attributed > total { return -1 }
	return total - attributed
}

// A new summary must cover at least one additional original message and
// preserve the newest turn. The caller must supply the exact reviewed plan.
pub fn durable_summary_cut(previous int, through int, total int, matches bool) bool
	ensures
		result == (matches && previous >= 0 && previous < through && through < total)
		!result || (through >= 1 && total >= 2 && total - through >= 1)
{
	if !matches || previous < 0 || through <= previous { return false }
	return through < total
}

// A dependency never grants a new owner, provider or approved budget.
// Each active predecessor has at most one direct successor.
pub fn durable_dependency(generation bool, active bool, owner bool, provider bool,
	policy bool, vacant bool) bool
	ensures
		result == (generation && active && owner && provider && policy && vacant)
{
	if !generation || !active || !vacant { return false }
	return owner && provider && policy
}

// Placement must use the committed answer after admission, never a later
// room head. Only an untouched, authorized task can consume this boundary.
pub fn durable_placement(queued int, answer int, head int, untouched bool, matching bool) bool
	ensures
		result == (queued > 1 && queued < answer && answer <= head && untouched && matching)
		!result || (head >= 3 && answer > 2)
{
	if !untouched || !matching || queued <= 1 { return false }
	return queued < answer && answer <= head
}
