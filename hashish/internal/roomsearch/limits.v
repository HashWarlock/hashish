module roomsearch

import encoding.utf8
import hashish.internal.contracts

// The pinned search contract measures a JavaScript string in UTF-16 units.
// A unit needs at most three bytes once encoded as UTF-8.
pub fn validate(query string, history bool, before int, limit int) ! {
	if query.len > 1500 || !utf8.validate_str(query) { return error('Invalid search query') }
	mut units := 0
	for ch in query {
		if ch < 128 || ch >= 192 { units++ }
		if ch >= 240 { units++ }
	}
	if !contracts.search_limits(history, units, before, limit) {
		return error('Invalid search query length, history bound or result limit')
	}
}
