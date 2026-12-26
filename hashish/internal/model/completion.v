module model

import hashish.internal.contracts
import json2

// Only an actual empty receipt may stand in for an assistant turn. Raw
// replay and indexed projections must interpret the same entry identically.
pub fn empty_assistant(entry map[string]json2.Any, reset int, revision int) bool {
	if str_field(entry, 'action') != 'respond' || 'message' in entry { return false }
	result := field(entry, 'result').as_map()
	return contracts.completion_receipt(str_field(entry, 'action'), str_field(entry, 'role'),
		str_field(entry, 'status'), 'message' in entry, str_field(result, 'stopReason'),
		encode(field(result, 'outputTokens')) == '0', field(entry, 'inherited').bool(), reset, revision)
}
