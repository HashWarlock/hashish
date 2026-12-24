module contracts

// A match is a local preference. Only a search in the original reviewed
// scope can change it, after the continuation was durably recorded.
pub fn match_receipt(consent bool, search bool, catalog_matches bool, packet_matches bool,
	request_matches bool) bool
	ensures
		result == (consent && search && catalog_matches && packet_matches && request_matches)
{
	return consent && search && catalog_matches && packet_matches && request_matches
}

// A manual edit after admission takes precedence, including a clear that
// left the same list. Never append a partial batch or write duplicates.
pub fn append_matches(admitted int, edited int, previous int, merged int) bool
	ensures
		result == (admitted > 0 && edited >= 0 && edited <= admitted
			&& previous >= 0 && previous < merged && merged <= 32)
{
	if admitted < 1 || edited < 0 || edited > admitted { return false }
	return previous >= 0 && previous < merged && merged <= 32
}
