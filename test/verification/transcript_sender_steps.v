module contracts

fn transcript_sender_is_not_authority(known bool, same bool, grant bool, drawn bool) bool
	ensures
		result
{
	action := transcript_take_back(true, known, same, grant, drawn)
	return transcript_reader(true, false, false)
		&& transcript_take_back(true, false, same, grant, drawn) == 0
		&& transcript_take_back(false, known, same, grant, drawn) == 0
		&& (action == 0 || (known && grant && transcript_reader(true, known, same)))
		&& transcript_withdrawal(action > 0, true, true, !drawn) == 0
		&& (transcript_withdrawal(action > 0, false, true, !drawn) == 2) == (action == 2)
		&& transcript_withdrawal(false, false, true, true) == 0
}

fn transcript_adjacent_after_removal(steer bool, same bool, author bool) bool
	ensures
		result
{
	visible := transcript_queue(steer, !steer, false, false, false)
	private := transcript_queue(steer, !steer, true, false, false)
	return transcript_share_note(visible, visible, same, author) == (same && author)
		&& !transcript_share_note(visible, private, same, author)
		&& !transcript_share_note(visible, false, same, author)
}

fn transcript_presence_then_role_change(here bool, count int, requested int) bool
	ensures
		result
{
	initial := transcript_chat_mode(true, 0, true, 2, false)
	kept := transcript_chat_mode(true, initial, here, count, false)
	return initial == 2 && kept == 2 && transcript_chat_mode(true, kept, here, count, true) == 1
		&& transcript_destination(true, kept == 2, false, true, requested) == 0
		&& transcript_destination(false, kept == 2, true, true, requested) == 0
		&& transcript_destination(true, kept == 2, true, false, 2) == 0
		&& transcript_destination(true, kept == 2, true, false, 1) == 1
		&& transcript_destination(true, kept == 2, true, true, 2) == 2
}

fn transcript_probe_revocation(same bool, valid bool, sends bool, count int, size int) bool
	requires
		count > 0 && count <= 4096
		size > count && size <= 4096
	ensures
		result
{
	stale := transcript_chat_probe(true, true, true, false, true)
	other := transcript_chat_probe(true, false, true, true, true)
	width := transcript_chat_prefix(size, count, false, -1, false)
	return !transcript_chat_member(stale, valid, same, sends)
		&& !transcript_chat_member(other, valid, same, sends)
		&& !transcript_chat_member(true, valid, true, sends)
		&& width > count && width <= size
		&& transcript_chat_prefix(1, width, false, -1, false) == 1
		&& transcript_chat_prefix(size, width, true, -1, false) == 1
}
