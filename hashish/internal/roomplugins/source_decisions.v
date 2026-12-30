module roomplugins

// The base owns source resolution, staging and publication. The control
// object owns scheduling, previews and the decision to submit a change.
import hashish.internal.contracts
import hashish.internal.model
import json2

const source_unavailable = 'Source control unavailable'
const source_gone = 'the lookup is gone (an hour, or a newer one): look it up again'

fn source_value(row json2.Any, key string) json2.Any {
	if row !is map[string]json2.Any { return json2.null }
	return model.field(row.as_map(), key)
}

fn source_text(row json2.Any, key string) string {
	v := source_value(row, key)
	return if v is string { v } else { '' }
}

fn source_flag(row json2.Any, key string) bool {
	v := source_value(row, key)
	return v is bool && v
}

fn source_list(row json2.Any, key string) []json2.Any {
	v := source_value(row, key)
	return if v is []json2.Any { v.as_array() } else { []json2.Any{} }
}

fn source_kind(row json2.Any) string {
	return source_text(row, 'kind')
}

fn source_key(row json2.Any) string {
	return source_text(row, 'source')
}

fn same_source_field(a json2.Any, b json2.Any, key string) bool {
	return model.encode(source_value(a, key)) == model.encode(source_value(b, key))
}

fn same_source_artifact(a json2.Any, b json2.Any) bool {
	if source_kind(a) != source_kind(b) { return false }
	match source_kind(a) {
		'npm' { return same_source_field(a, b, 'name') && same_source_field(a, b, 'version') }
		'dir' { return same_source_field(a, b, 'path') }
		'git' {
			ar := source_value(a, 'ref')
			br := source_value(b, 'ref')
			return same_source_field(a, b, 'url') && same_source_field(a, b, 'commit')
				&& source_kind(ar) == source_kind(br) && (source_kind(ar) !in ['branch', 'tag']
				|| same_source_field(ar, br, 'name'))
		}
		else { return false }
	}
}

struct SourceTicket {
	issued i64
	copy   json2.Any
}

fn (t SourceTicket) valid_at(now i64) bool {
	return contracts.control_ticket(t.issued, now)
}

fn (s &SourceDesk) authorized() bool {
	return contracts.control_authority(s.open, s.grant, s.owner())
}

fn (s &SourceDesk) due(now i64) bool {
	return contracts.control_due(s.ready, s.automatic(), s.started, s.saved.last, now)
}

fn check_candidate(row json2.Any) bool {
	return contracts.control_check(source_flag(row, 'admitted'), source_text(row, 'case') == 'current',
		source_flag(row, 'pinned'), source_kind(source_value(row, 'running')) in ['npm', 'git'])
}

fn (r &SourceChecks) room() bool {
	return contracts.control_slot(r.active, r.queue.len)
}

fn (s &SourceDesk) shown(row json2.Any) json2.Any {
	if !source_flag(row, 'admitted') { return json2.null }
	saved := s.saved.results[source_key(row)] or { return json2.null }
	if !contracts.control_observed(same_source_field(row, saved, 'request'),
		same_source_field(row, saved, 'revision'),
		same_source_artifact(source_value(row, 'running'), source_value(saved, 'against'))) {
		return json2.null
	}
	return {
		'result':    source_value(saved, 'result')
		'checkedAt': source_value(saved, 'checkedAt')
	}
}

fn (s &SourceDesk) target(row json2.Any, explicit bool) ?SourceTarget {
	result := source_value(s.shown(row), 'result')
	mode := contracts.control_target(source_flag(row, 'admitted'), source_flag(row, 'pinned'),
		explicit, source_kind(result) == 'available')
	if mode == 0 { return none }
	if mode == 2 { return SourceTarget{row, source_value(result, 'to')} }
	return SourceTarget{row, json2.null}
}

struct SourceTarget {
	row json2.Any
	to  json2.Any
}

fn (t SourceTarget) accepts(staged json2.Any) bool {
	return source_key(staged) == source_key(t.row) && same_source_field(t.row, staged, 'request')
		&& (t.to is json2.Null || same_source_artifact(t.to, source_value(staged, 'artifact')))
}

fn (t SourceTarget) update_action(staged json2.Any) int {
	against := source_value(staged, 'against')
	return contracts.control_update(source_key(staged) == source_key(t.row)
		&& same_source_field(t.row, staged, 'request'), same_source_field(t.row, against, 'revision'),
		same_source_field(t.row, against, 'generation'), t.to is json2.Null
			|| same_source_artifact(t.to, source_value(staged, 'artifact')),
		same_source_artifact(source_value(staged, 'artifact'), source_value(t.row, 'running')))
}

fn reconcile_candidate(row json2.Any) bool {
	return contracts.control_reconcile(source_flag(row, 'admitted'), source_text(row, 'layer') == 'admin',
		source_text(row, 'case') == 'current', source_value(row, 'pending') !is json2.Null,
		source_kind(source_value(row, 'state')) == 'failed')
}

fn need_source_copy(row json2.Any) bool {
	return contracts.control_fetch(source_text(row, 'case') == 'dropped',
		source_kind(source_value(row, 'pending')) == 'install',
		same_source_artifact(source_value(row, 'running'), source_value(row, 'wanted')))
}

fn can_retry_source(row json2.Any) bool {
	return contracts.control_source_retry(source_flag(row, 'admitted'), source_text(row, 'case') == 'current',
		source_value(row, 'pending') !is json2.Null, source_kind(source_value(row, 'state')) == 'ready')
}

fn (j &SourceJob) allow_follow(staged bool) bool {
	return contracts.control_follow(staged, source_text(j.target.row, 'case') == 'unshadowed', j.left)
}

fn (j &SourceJob) release_copies() bool {
	return contracts.control_discard(j.copies.len > 0, j.submitted, j.left)
}

fn (s &SourceDesk) allow_switch(j &SourceJob) bool {
	return contracts.control_switch(source_kind(j.answer) == 'installed', j.turn_on.len > 0,
		j.turn_on.all(it in j.offered), s.authorized())
}
