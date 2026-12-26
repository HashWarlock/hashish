module contracts

fn output_settle(live bool, retained bool) (claim int, retry int)
	ensures
		(claim == 3) == (live && retained)
		retry == 0
{
	phase := tool_stream_step(1, live, 3)
	first := tool_stream_step(phase, retained, 4)
	return first, tool_stream_step(first, true, 4)
}

fn output_late(phase int, event int) int
	requires
		phase >= 2 && phase <= 3
		event >= 1 && event <= 3
	ensures
		result == 0
{
	return tool_stream_step(phase, true, event)
}

fn output_continue(live bool) (data int, scheduled int, before_stop int)
	ensures
		data == 1
		(scheduled == 1) == live
		(before_stop == 2) == live
{
	accepted := tool_stream_step(1, true, 1)
	progress := tool_stream_step(accepted, live, 2)
	return accepted, progress, tool_stream_step(progress, true, 3)
}

fn output_head_skip(bytes i64, lines i64, ends bool) bool
	ensures
		!result
{
	return output_skip_valid(false, bytes, lines, ends)
}
