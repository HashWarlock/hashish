module roomplugins

import hashish.internal.model
import json2

struct CardTerms {
	active   string
	complete string
	failure  string
	summary  string
	single   bool
}

fn card_terms(tool string) !CardTerms {
	if tool !in control_tool_names() { return error(owner_invalid) }
	return match tool[control_prefix.len..] {
		'apply' { CardTerms{'Applying', 'Applied', 'ApplyFailed', 'Applies', true} }
		'config' { CardTerms{'ConfigReading', 'ConfigRead', 'ConfigFailed', 'ConfigReads', false} }
		'errors' { CardTerms{'ErrorsReading', 'ErrorsRead', 'ErrorsFailed', 'ErrorsReads', false} }
		'restart' { CardTerms{'Restarting', 'Restarted', 'RestartFailed', 'Restarts', true} }
		'list' { CardTerms{'Listing', 'Listed', 'ListFailed', 'Lists', false} }
		'switch' { CardTerms{'Switching', 'Switched', 'SwitchFailed', 'Switches', true} }
		'sources' {
			CardTerms{'SourcesReading', 'SourcesRead', 'SourcesFailed', 'SourcesReads', false}
		}
		'install' { CardTerms{'Installing', 'Installed', 'InstallFailed', 'Installs', true} }
		'remove' { CardTerms{'Removing', 'Removed', 'RemoveFailed', 'Removals', true} }
		'update' { CardTerms{'Updating', 'Updated', 'UpdateFailed', 'Updates', true} }
		'retry' { CardTerms{'Retrying', 'Retried', 'RetryFailed', 'Retries', true} }
		'check_updates' { CardTerms{'Checking', 'Checked', 'CheckFailed', 'Checks', false} }
		'new' { CardTerms{'Making', 'Made', 'MakeFailed', 'Makes', true} }
		else { return error(owner_invalid) }
	}
}

fn card_message(key string, params []json2.Any) json2.Any {
	return {
		'key':    json2.Any('card' + key)
		'params': params
	}
}

// Only pass the transcript projection visible to this reader. Never echo
// raw arguments, partial JSON, local paths or a credential-bearing URL.
pub fn control_card(tool string, status string, text string, count int, place string) !string {
	terms := card_terms(tool)!
	if status !in ['running', 'done', 'error', 'interrupted', 'cancelled'] || count < 1 || place !in [
		'first',
		'later',
	] {
		return error(owner_invalid)
	}
	args := source_body(text) or { return error(owner_invalid) }
	failed := status in ['error', 'interrupted', 'cancelled']
	done := status == 'done'
	mut key := if failed {
		terms.failure
	} else if done {
		terms.complete
	} else {
		terms.active
	}
	mut params := []json2.Any{}
	mut label := ''
	if !failed && source_kind(args) == 'object' {
		value := source_value(args, 'value')
		method := tool[control_prefix.len..]
		if method == 'switch' && source_value(value, 'on') is bool {
			names := source_names(source_value(value, 'plugins')) or { []string{} }
			if names.len > 0 {
				key = if done { 'Turned' } else { 'Turning' }
				key += if source_flag(value, 'on') { 'On' } else { 'Off' }
				if names.len == 1 {
					label = names[0]
				} else {
					key += 'Many'
					params << json2.Any(names.len)
				}
			}
		} else if method in ['install', 'remove', 'update', 'retry'] {
			target := source_key(value)
			if (target.starts_with('git:') || target.starts_with('npm:')) && source_request_safe(target) {
				label = target
				key += 'Source'
			}
		}
	}
	if label != '' { params << json2.Any(label) }
	mut output := {
		'kind':       json2.Any('tool')
		'verb':       card_message(key, params)
		'standalone': json2.Any(terms.single)
		'summary':    json2.Any({
			'message': card_message(terms.summary, [json2.Any(count), json2.Any(place)])
			'count':   count
		})
	}
	if label != '' { output['object'] = json2.Any(label) }
	return model.encode(output)
}
