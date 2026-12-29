module contracts

// Operation numbers follow the worker's fixed verb table. Only reads and
// classification may run again after an ambiguous outcome.
pub fn model_call_replay(op int) bool
	ensures
		result == (op == 1 || op == 2 || op == 4)
		!result || (op != 3 && op != 5 && op != 6)
{
	return op == 1 || op == 2 || op == 4
}

// Bound the number of blocks before decoding. A classifier has optional
// pictures. An image request must contain at least one input block.
pub fn model_call_input(op int, count int, pictures int, accepts_images bool) bool
	ensures
		result == (((op == 2 && count >= 0 && count <= 16 && count == pictures) ||
			(op == 3 && count >= 1 && count <= 32 && pictures >= 0 && pictures <= count))
			&& (pictures == 0 || accepts_images))
		!result || (pictures >= 0 && pictures <= count && count <= 32)
{
	if pictures < 0 || pictures > count || (pictures != 0 && !accepts_images) { return false }
	if op == 2 { return count == pictures && count <= 16 }
	return op == 3 && count >= 1 && count <= 32
}

pub fn model_dispatch(op int, held bool, same_grant bool, matching bool, input bool, machine bool) bool
	ensures
		result == (held && same_grant && matching && input && (op == 2 || (op == 3 && machine)))
		!result || (held && same_grant && matching && input)
		!result || op != 3 || machine
{
	if !held || !same_grant || !matching || !input { return false }
	return op == 2 || (op == 3 && machine)
}

// Tool and provider authority can change independently while waiting on
// a remote response. Neither the original grant nor partial output suffices.
pub fn model_upload(dispatched bool, held bool, same_grant bool, stopped bool, pictures int) bool
	ensures
		result == (dispatched && held && same_grant && stopped && pictures > 0 && pictures <= 32)
		!result || (held && same_grant && stopped)
{
	return dispatched && held && same_grant && stopped && pictures > 0 && pictures <= 32
}
