module contracts

fn model_restart(op int, current bool) bool
	ensures
		!result || (op == 1 || op == 2 || op == 4)
		result == (current && (op == 1 || op == 2 || op == 4))
{
	saved := model_call_replay(op)
	return code_action(4, false, false, saved, current, false) == 3
}

fn model_revoked_before_save(epoch int, live bool, on bool, grant bool, stopped bool, count int) bool
	ensures
		result == (epoch == 1 && live && on && grant && stopped && count > 0 && count <= 32)
{
	held := tool_switch_call(true, true, 1, 1, true, true, false, false)
	input := model_call_input(3, 1, 0, false)
	called := model_dispatch(3, held, true, true, input, true)
	after := tool_switch_call(live, true, 1, epoch, true, on, false, false)
	return model_upload(called, after, grant, stopped, count)
}

fn model_text_classifier(count int, enabled bool) bool
	ensures
		result == (enabled && count == 0)
{
	valid := model_call_input(2, count, count, false)
	return model_dispatch(2, enabled, true, true, valid, false)
}
