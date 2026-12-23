module contracts

// The Markdown document plugin admits up to 100 sequential replacements
// or 50 quoted comments per operation.
pub fn document_batch(edits bool, count int) bool
	ensures
		result == (count >= 1 && ((edits && count <= 100) || (!edits && count <= 50)))
{
	if count < 1 { return false }
	if edits { return count <= 100 }
	return count <= 50
}

// Bound every intermediate UTF-8 result before constructing it. A deletion
// is valid here. The file writer validates the final file separately.
pub fn document_replace(bytes int, removed int, added int) bool
	ensures
		result == (bytes <= 4096 && removed > 0 && removed <= bytes && added >= 0 && added <= 4096
			&& bytes - removed + added <= 4096)
{
	if bytes > 4096 || removed <= 0 || removed > bytes || added < 0 { return false }
	return added <= 4096 - (bytes - removed)
}

// UTF-16 ranges are half-open. A negative result rejects the range before
// accessing the boundary table. The caller also checks scalar boundaries.
pub fn document_quote_end(start int, end int, units int) int
	ensures
		(result == -1) == (units > 4096 || start < 0 || end <= start || end > units)
		result == -1 || (result > start && result <= end && result <= start + 2000)
		result == -1 || result == end || result == start + 2000
{
	if units > 4096 || start < 0 || end <= start || end > units { return -1 }
	if end - start > 2000 { return start + 2000 }
	return end
}
