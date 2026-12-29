module contracts

fn frame_late_answer(approved bool, same bool, pending bool, size int) bool
	ensures
		result
{
	initial := widget_admission(approved, same, true, 'answer', pending)
	state := widget_payload('answer',size)
	accepted := initial && state == 1
	replay := widget_admission(approved, same, true, 'answer', false)
	return !replay && accepted == (approved && same && pending && size >= 0 && size <= 1048576)
}

fn frame_withdrawn_send(size int, channel bool) bool
	ensures
		result
{
	before := widget_admission(true, true, channel, 'send', false)
	after := widget_admission(false, true, channel, 'send', false)
	body := widget_payload('send',size)
	return !after && (!before || body == 0 || (size > 0 && size <= 65536))
}
