module contracts

// Source identity is supplied by the host, never by the message.
// Only answers can consume an outstanding request on this frame.
pub fn widget_admission(approved bool, same bool, channel bool, kind string, pending bool) bool
	ensures
		result == (approved && same && channel && (kind == 'ready' || kind == 'send' ||
			kind == 'change' || kind == 'presence-set' || kind == 'error' || (kind == 'answer' && pending)))
		kind != 'answer' || pending || !result
		same || !result
		approved || !result
{
	if !approved || !same || !channel { return false }
	if kind == 'answer' { return pending }
	return kind == 'ready' || kind == 'send' || kind == 'change' || kind == 'presence-set' || kind == 'error'
}

// 0 reject, 1 pass, 2 settle an oversized answer as a failure.
pub fn widget_payload(kind string, size int) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (kind == 'answer' && size > 1048576)
		(result == 1) == ((kind == 'answer' && size >= 0 && size <= 1048576)
			|| (kind == 'send' && size > 0 && size <= 65536)
			|| ((kind == 'presence-set' || kind == 'change') && size > 0 && size <= 4096))
{
	if size < 0 { return 0 }
	if kind == 'answer' { return if size > 1048576 { 2 } else { 1 } }
	if size == 0 { return 0 }
	if kind == 'send' && size <= 65536 { return 1 }
	if (kind == 'presence-set' || kind == 'change') && size <= 4096 { return 1 }
	return 0
}

pub fn debug_route(legal bool, size int, key int, digits bool, positive bool) bool
	ensures
		result == (legal && (size == 0 || size == 1 || (size == 2 && key > 0 && key <= 20 && digits && positive)))
		!result || size != 2 || positive
{
	return legal && (size == 0 || size == 1 || (size == 2 && key > 0 && key <= 20 && digits && positive))
}
