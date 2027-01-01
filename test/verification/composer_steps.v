module contracts

// No routing decision under an input method or a popup can submit
// through the field, even if a personal key matches several commands.
fn composer_ime_isolation(mode int, touch bool, queue bool, send bool, chat bool, stop bool) bool
	ensures
		result
{
	in_ime := prompt_session(false, 229, false, false, touch, queue, send, true, true, chat,
		true, stop, true, true)
	in_menu := prompt_session(false, 13, false, true, touch, queue, send, false, false, chat,
		false, stop, true, true)
	return in_ime == 0 && in_menu == 0
		&& prompt_delivery(in_ime, mode, true, false, true, false) == 0
		&& prompt_delivery(in_menu, mode, true, false, true, false) == 0
}

// An unresolved saved chat retains both regular and alternate drafts.
// After an answer, a fresh press may use only the permitted destination.
fn composer_saved_chat(grant bool, content bool, failed bool) bool
	ensures
		result
{
	enter := prompt_session(false, 13, false, false, false, false, true, false, false,
		true, false, false, false, false)
	alternate := prompt_session(false, 13, false, false, false, false, false, false, true,
		true, true, false, false, false)
	return enter == 2 && alternate == 4
		&& prompt_delivery(enter, 2, grant, true, content, failed) == 0
		&& prompt_delivery(alternate, 2, grant, true, content, failed) == 0
		&& transcript_destination(grant, true, false, false, 1) == 0
		&& (prompt_delivery(enter, 2, grant, false, content, failed) == 3) == (grant && content && !failed)
		&& (prompt_delivery(alternate, 2, grant, false, content, failed) == 1) == (grant && content && !failed)
		&& prompt_delivery(alternate, 0, true, false, true, false) == 0
}

fn composer_queue_then_stop(running bool, empty bool, grant bool) bool
	ensures
		result
{
	queue := prompt_session(false, 13, false, false, false, true, true, true, true, true,
		true, false, running, empty)
	stop := prompt_session(false, 27, false, false, false, false, false, false, false, true,
		false, true, running, empty)
	return queue == 3 && (prompt_delivery(queue, 1, grant, false, true, false) == 2) == grant
		&& (prompt_delivery(queue, 2, grant, false, true, false) == 4) == grant
		&& (stop == 6) == (running && empty)
		&& prompt_delivery(stop, 2, true, false, true, false) == 0
		&& !prompt_notice(true, true, true)
		&& prompt_notice(true, true, false)
}
