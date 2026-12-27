module durable

import encoding.utf8
import hashish.internal.model { field, parse_json, plan_id, str_field, valid_digest, valid_principal, valid_thinking_level }
import hashish.internal.roomfs
import hashish.internal.schema { catalog_blank, schema_integer }
import hashish.internal.security { outcome_matches }
import json2

fn valid_name(value string) bool {
	return value.len in 1 .. 65 && value[0] >= `a` && value[0] <= `z`
		&& value.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`.`, `_`, `-`])
}

fn validate_actor(actor string) ! {
	agent, user := actor.split_once('@') or { return error('Expected signed-in actor') }
	if !valid_name(agent) || !valid_principal(user) { return error('Invalid Vroom actor') }
}

fn validate_scope(product string) ! {
	if !roomfs.valid_product(product) { return error('Invalid Vroom product') }
}

fn validate_id(id string) ! {
	if !roomfs.valid_room(id) { return error('Expected a lowercase Vroom UUID') }
}

fn number(value json2.Any) !int {
	n, outside := schema_integer(value)
	if outside != 0 || n < 0 || n > 2147483647 { return error('Expected a nonnegative integer') }
	return int(n)
}

fn safe_text(value string, limit int, multiline bool) bool {
	return value.len <= limit && utf8.validate_str(value)
		&& !value.bytes().any(it == 127 || (it < 32 && !(multiline && it in [`\n`, `\t`, `\r`])))
		&& outcome_matches('noCredentials', json2.Any(json2.null), value)
}

// Inspect both the supplied bytes and decoded keys and values. A JSON
// payload can also arrive as a regular chat message, prompt or comment.
fn validate_text(value string, limit int, multiline bool, require_json bool) ! {
	if !safe_text(value, limit, multiline) || catalog_blank(value) {
		return error('Expected nonblank UTF-8 text within the byte limit without credentials')
	}
	decoded := parse_json(value) or {
		if require_json { return error('Invalid Vroom JSON file') }
		return
	}
	// Plain text may be the word "null". The outcome checker treats an
	// actual null input as missing evidence for a required JSON document.
	if decoded is json2.Null && !require_json { return }
	if !outcome_matches('noCredentials', json2.Any(json2.null), decoded) {
		return error('Vroom content cannot contain credentials')
	}
}

fn text_ok(value string, limit int, multiline bool) bool {
	validate_text(value, limit, multiline, false) or { return false }
	return true
}

// The engine resolves a requested level against the approved model.
// A missing pair leaves the worker's original behavior in effect. An
// explicit "off" is still a choice that must survive an exact retry.
fn valid_thinking_choice(data map[string]json2.Any) bool {
	if 'thinkingLevel' !in data && 'runThinkingLevel' !in data { return true }
	return 'modelId' in data && valid_thinking_level(str_field(data, 'thinkingLevel'))
		&& valid_thinking_level(str_field(data, 'runThinkingLevel'))
}

fn choice_fields(args map[string]json2.Any) []string {
	mut names := ['provider']
	if 'modelId' in args { names << 'modelId' }
	if 'thinkingLevel' in args { names << ['thinkingLevel', 'runThinkingLevel'] }
	return names
}

// The broker binds the actor and product. Never let a submitted record
// assign its own author, lease, timestamps, result or arbitrary metadata.
fn validate(args map[string]json2.Any, operation string) !int {
	id := str_field(args, 'id')
	validate_id(id)!
	validate_id(str_field(args, 'requestId'))!
	revision := number(field(args, 'revision'))!
	action := str_field(args, 'action')
	fields := match action {
		'create', 'rename' { ['title'] }
		'fork' { ['title', 'sourceId', 'sourceRevision'] }
		'message' { ['message'] }
		'compact' { ['message', 'hash', 'keepRecentTokens'] }
		'set_provider' { choice_fields(args) }
		'set_compaction' {
			mut names := choice_fields(args)
			names << 'profile'
			names
		}
		'tool_search', 'clear_tools' { ['toolNames', 'selectionDigest'] }
		'put_file' { ['path', 'content'] }
		'edit_file' { ['path', 'hash', 'edits'] }
		'comment_file' { ['path', 'hash', 'comments'] }
		'move_file' { ['path', 'destination'] }
		'remove_file' { ['path'] }
		'pin' { ['target', 'hash'] }
		'unpin' { ['target'] }
		'reset' {
			mut names := []string{}
			if 'message' in args { names << 'message' }
			if 'taskId' in args { names << 'taskId' }
			names
		}
		'archive', 'restore' { []string{} }
		'submit' { ['skill', 'target', 'hash'] }
		'generate' {
			mut names := choice_fields(args)
			if model.discovery_requested(args)! {
				names << ['allowToolSearch', 'toolSearchDigest']
				if 'includeSavedTools' in args { names << 'includeSavedTools' }
				if 'saveToolMatches' in args { names << 'saveToolMatches' }
			}
			names << ['prompt', 'contextDigest', 'policyDigest']
			if 'onOverflow' in args {
				if !overflow_eligible(args) { return error('Overflow consent requires a direct turn') }
				overflow_consent(field(args, 'onOverflow'))!
				names << 'onOverflow'
			}
			if 'includeTools' in args {
				if field(args, 'includeTools') != json2.Any(true) { return error('Expected explicit tool selection') }
				names << 'includeTools'
			}
			if 'retainToolResults' in args {
				if !retained_reads(args) { return error('Retention requires approved fixed catalog reads') }
				names << 'retainToolResults'
			}
			if 'allowToolCalls' in args {
				if field(args, 'allowToolCalls') != json2.Any(true) || 'includeTools' !in args
					|| 'retryPolicy' in args || 'maxPolls' in args {
					return error('Expected explicit model read authorization')
				}
				names << 'allowToolCalls'
				if 'toolCallLimit' in args {
					model.tool_call_limit(args, 4)!
					names << 'toolCallLimit'
				}
			}
			if 'attachments' in args {
				validate_attachments(field(args, 'attachments'), revision)!
				names << 'attachments'
			}
			if 'wakeAt' in args {
				start_ms(field(args, 'wakeAt'))!
				names << 'wakeAt'
			}
			if 'waitForRelease' in args {
				if field(args, 'waitForRelease') != json2.Any(true) { return error('Expected a release hold') }
				names << 'waitForRelease'
			}
			if 'afterTaskId' in args {
				if 'wakeAt' in args || 'waitForRelease' in args {
					return error('A follow-up cannot set a start condition')
				}
				parent := str_field(args, 'afterTaskId')
				validate_id(parent)!
				if parent == str_field(args, 'requestId') { return error('A task cannot follow itself') }
				names << 'afterTaskId'
			}
			if 'retryPolicy' in args {
				schema.retry_policy(field(args, 'retryPolicy'))!
				names << 'retryPolicy'
				if 'maxPolls' in args {
					poll_limit(field(args, 'maxPolls'))!
					names << 'maxPolls'
				}
			}
			names
		}
		'abort', 'release' { ['taskId'] }
		else { return error('Unknown Vroom operation') }
	}
	expected := if action in ['submit', 'generate', 'abort', 'release', 'compact', 'set_provider', 'set_compaction', 'tool_search', 'clear_tools'] { action } else { 'apply' }
	if operation != expected || args.len != 4 + fields.len || fields.any(it !in args) {
		return error('Unexpected Vroom request fields')
	}
	if 'title' in fields && !text_ok(str_field(args, 'title'), 160, false) {
		return error('Expected a nonblank title up to 160 UTF-8 bytes without credentials')
	}
	if 'modelId' in args && (str_field(args, 'provider') == '' || !valid_model(str_field(args, 'modelId'))) {
		return error('Expected a model ID with a provider')
	}
	if !valid_thinking_choice(args) {
		return error('Expected requested and effective thinking levels with a model ID')
	}
	if action == 'set_compaction' {
		profile := field(args, 'profile')
		provider := field(args, 'provider')
		if provider !is string || profile !is string || ((provider != '' || profile != '')
			&& (!valid_name(provider) || !plan_id(profile))) {
			return error('Expected an approved provider and compaction profile or two empty strings')
		}
	}
	if action == 'set_provider' {
		// Only an explicitly empty string clears the setting. str_field
		// alone would also accept null and other non-string values.
		provider := field(args, 'provider')
		if provider !is string || (provider != '' && !valid_name(provider)) {
			return error('Expected a provider alias or an empty string')
		}
	}
	if action == 'compact' {
		keep := number(field(args, 'keepRecentTokens'))!
		if keep !in 1 .. 20001 || !text_ok(str_field(args, 'message'), 1024, true) {
			return error('Expected 1 to 20000 recent tokens and a nonblank summary up to 1024 UTF-8 bytes without credentials')
		}
	}
	if 'message' in fields && !text_ok(str_field(args, 'message'), 4096, true) {
		return error('Expected a nonblank message up to 4096 UTF-8 bytes without credentials')
	}
	if 'path' in fields { validate_file_path(str_field(args, 'path'))! }
	if 'destination' in fields { validate_file_path(str_field(args, 'destination'))! }
	if 'content' in fields { validate_file_content(str_field(args, 'path'), str_field(args, 'content'))! }
	if 'target' in fields && !text_ok(str_field(args, 'target'), 2048, false) {
		return error('Expected a catalog target')
	}
	if 'hash' in fields && !valid_digest(str_field(args, 'hash')) {
		return error('Expected a SHA-256 revision digest')
	}
	if action == 'fork' {
		source := str_field(args, 'sourceId')
		validate_id(source)!
		if source == id || number(field(args, 'sourceRevision'))! == 0 {
			return error('Expected another Vroom and a committed revision')
		}
	}
	if action == 'submit' && !valid_name(str_field(args, 'skill')) {
		return error('Expected an authorized skill name')
	}
	if action == 'generate' {
		if !valid_name(str_field(args, 'provider'))
			|| !valid_digest(str_field(args, 'contextDigest'))
			|| !valid_digest(str_field(args, 'policyDigest')) {
			return error('Expected an authorized provider and context and policy digests')
		}
		if !text_ok(str_field(args, 'prompt'), 4096, true) {
			return error('Expected a nonblank prompt up to 4096 UTF-8 bytes without credentials')
		}
	}
	if 'taskId' in fields { validate_id(str_field(args, 'taskId'))! }
	return revision
}
