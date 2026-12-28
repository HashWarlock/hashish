module contracts

// This route is private to the interactive map. It grants no new skill.
pub fn prompt_upload_route(tool string, fields int, has_args bool, has_product bool) bool
	ensures
		result == (tool == 'vroom.upload' && fields == 3 && has_args && has_product)
{
	return tool == 'vroom.upload' && fields == 3 && has_args && has_product
}

pub fn prompt_upload_request(fields int, revision i64, outside int, bytes int, valid_names bool) bool
	ensures
		result == (fields == 5 && outside == 0 && revision > 0 && revision < 2147483647
			&& bytes >= 1 && bytes <= 4096 && valid_names)
{
	if fields != 5 || outside != 0 || revision <= 0 || revision >= 2147483647 { return false }
	return valid_names && bytes > 0 && bytes <= 4096
}

// Inspect the immutable base of the write, even after a lost reply. A
// successful retry may already have created the path at the next revision.
pub fn prompt_upload_base(expected int, actual int, open bool, count int, occupied bool) bool
	ensures
		result == (expected > 0 && expected < 2147483647 && actual == expected
			&& open && count >= 0 && count < 64 && !occupied)
{
	if expected <= 0 || expected >= 2147483647 || actual != expected || !open { return false }
	return count >= 0 && count < 64 && !occupied
}

pub fn prompt_upload_receipt(base int, saved int, same_scope bool, same_request bool, put_file bool) bool
	ensures
		result == (base > 0 && base < 2147483647 && saved == base + 1
			&& same_scope && same_request && put_file)
		!result || saved > base
{
	if base <= 0 || base >= 2147483647 || saved != base + 1 { return false }
	return same_scope && same_request && put_file
}
