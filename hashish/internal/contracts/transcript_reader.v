module contracts

// View-only projection after the host has authorized a complete room read.
// No supplemental response for a watch, filtered history or another scope.
pub fn transcript_projection(opted bool, full bool, product bool, room bool, entries bool) bool
	ensures
		result == (opted && full && product && room && entries)
{
	return opted && full && product && room && entries
}

pub fn transcript_candidate(human bool, document bool, marker bool, bytes int, remaining int) bool
	ensures
		result == (human && !document && marker && bytes > 0 && bytes <= 4096
			&& bytes <= remaining && remaining <= 262144)
{
	return human && !document && marker && bytes > 0 && bytes <= 4096
		&& bytes <= remaining && remaining <= 262144
}

pub fn transcript_blocks(quoted bool, count int, remaining int) bool
	ensures
		result == (quoted && count > 0 && count <= remaining && remaining <= 2048)
{
	return quoted && count > 0 && count <= remaining && remaining <= 2048
}
