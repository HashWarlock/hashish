module contracts

// Operations 1 through 4 are read, change, create and expand a mention.
// This is the role floor shared by discovery and live authorization.
pub fn document_role(rank int, operation int) bool
	ensures
		result == (rank >= 1 && rank <= 4 && operation >= 1 && operation <= 4
			&& (operation != 2 || rank >= 2) && (operation != 3 || rank >= 3))
{
	if rank < 1 || rank > 4 || operation < 1 || operation > 4 { return false }
	if operation == 3 { return rank >= 3 }
	return operation != 2 || rank >= 2
}

// Role ranks follow the workspace resolver. A signed-in worker has
// no implicit ownership of what it creates. Each tool also needs Work
// and its own live approval. 1 read, 2 write/edit, 3 make, 4 mention.
pub fn document_worker_allowed(rank int, operation int, member bool, work bool,
	approved bool, context bool, bound bool, epoch i64, now i64, expires i64) bool
	ensures
		result == (member && work && approved && bound && rank >= 1 && rank <= 4
			&& operation >= 1 && operation <= 4 && epoch > 0 && now >= 0 && now < expires
			&& (operation != 2 || rank >= 2) && (operation != 3 || rank >= 3)
			&& (operation != 4 || context))
		!result || operation != 4 || context
		!result || operation != 3 || rank >= 3
		!result || operation != 2 || rank >= 2
		!result || (bound && approved && epoch > 0 && expires > now)
{
	return document_role(rank, operation) && member && work && approved && bound
		&& epoch > 0 && now >= 0 && now < expires && (operation != 4 || context)
}

// No cross-scope substitutions or epoch changes between admission and
// release. An expired initial grant cannot be extended in flight.
pub fn document_worker_held(allowed bool, same bool, epoch i64, held i64, now i64, deadline i64) bool
	ensures
		result == (allowed && same && epoch > 0 && epoch == held && now >= 0 && now < deadline)
		!result || (same && held > 0 && held == epoch)
{
	return allowed && same && epoch > 0 && epoch == held && now >= 0 && now < deadline
}

// Reject mixed shapes before any reader is called. An omitted Markdown
// field and an explicitly empty string are distinct for a write.
pub fn document_tool_shape(operation int, id bool, name bool, workspace bool, markdown bool,
	edits bool, count int) bool
	ensures
		result == ((operation == 1 && id && !name && !workspace && !markdown && !edits && count == 0)
			|| (operation == 2 && id && !name && !workspace && markdown && !edits && count == 0)
			|| (operation == 3 && !id && name && !edits && count == 0)
			|| (operation == 4 && id && !name && !workspace && !markdown && edits && count > 0 && count <= 100))
		!result || (operation == 3 && !id) || (id && !name && !workspace)
{
	if operation == 3 { return !id && name && !edits && count == 0 }
	if !id || name || workspace { return false }
	if operation == 4 { return !markdown && edits && count >= 1 && count <= 100 }
	if edits || count != 0 { return false }
	if operation == 2 { return markdown }
	return operation == 1 && !markdown
}

// Bounds for a highlight matched at an exact source position. A short
// match is valid only when the selection label may have been truncated.
pub fn document_mark(start int, end int, matched int, label int, units int) bool
	ensures
		result == (start >= 0 && start < matched && matched <= end && end <= units
			&& units <= 2097152 && label > 0 && label <= 2000 && (matched == end || label >= 1999))
		!result || (matched <= end && label > 0)
		!result || label >= 1999 || matched == end
{
	if start < 0 || matched <= start || matched > end || end > units || units > 2097152
		|| label < 1 || label > 2000 { return false }
	return matched == end || label >= 1999
}
