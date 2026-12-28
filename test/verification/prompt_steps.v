module contracts

// Only the version directly after a create can be previewed. A receipt
// replayed after the room advanced cannot silently refresh a selection.
pub fn prompt_upload_preview_step(base int, saved int, head int, index int, count int) bool
	ensures
		result
{
	if !prompt_upload_base(base, base, true, count, false)
		|| !prompt_upload_receipt(base, saved, true, true, true) { return true }
	return !prompt_upload_base(base, saved, true, count + 1, false)
		&& !prompt_upload_base(saved, saved, true, count + 1, true)
		&& (!attachment_slot(index, saved, head, false, true) || head == base + 1)
}

pub fn prompt_upload_retry_step(base int, saved int, put_file bool, same bool, request bool) bool
	ensures
		result
{
	if !prompt_upload_receipt(base, saved, true, true, true) { return true }
	return prompt_upload_receipt(base, saved, same, request, put_file) == (same && request && put_file)
		&& !prompt_upload_receipt(saved, saved, true, true, true)
}
