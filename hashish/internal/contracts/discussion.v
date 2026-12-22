module contracts

// A message refers to the exact revision observed in the catalog. The
// adapter validates UTF-8 and checks for blanks, controls and credentials.
pub fn comment_allowed(current bool, safe bool, size int) bool
	ensures
		result == (current && safe && size >= 1 && size <= 4096)
{
	return current && safe && size > 0 && size <= 4096
}

// Replies cannot cross a product, a catalog node, or a revision. Only a
// top-level comment can start a thread.
pub fn reply_allowed(same_target bool, same_revision bool, parent_is_root bool) bool
	ensures
		result == (same_target && same_revision && parent_is_root)
{
	return same_target && same_revision && parent_is_root
}

// The principal comparison ignores the selected agent. A second role on
// the same account cannot turn a submission into accepted evidence.
pub fn comment_review_allowed(verdict string, current bool, pending bool, independent bool) bool
	ensures
		result == ((verdict == 'accept' || verdict == 'reject') && current && pending && independent)
{
	if !current || !pending || !independent {
		return false
	}
	return verdict == 'accept' || verdict == 'reject'
}

// Sharing a comment on the map and making its text available to context
// queries are separate decisions. Recheck the binding on every graph build.
pub fn comment_visible(status string, current bool, independent bool) bool
	ensures
		result == (status == 'accepted' && current && independent)
{
	return current && independent && status == 'accepted'
}
