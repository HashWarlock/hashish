module contracts

// Allow one read selector at a time. A revision can qualify a tree or a
// file, never a query, transcript read or watch.
pub fn room_file_read(has_id bool, list bool, file bool, has_revision bool, count int) bool
	ensures
		result == (has_id && list != file && ((has_revision && count == 3)
			|| (!has_revision && count == 2)))
{
	if !has_id || list == file { return false }
	if has_revision { return count == 3 }
	return count == 2
}
