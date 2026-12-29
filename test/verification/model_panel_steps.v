module contracts

fn model_panel_concurrent(other int, access bool) bool
	ensures
		result == (access && (other == 0 || other == 3))
{
	first := model_panel_step(0, 1, true, false)
	return !model_panel_ready(true, false, false, 0, first)
		&& model_panel_ready(access, false, false, 0, other)
}

fn model_panel_retry(same bool) bool
	ensures
		result == same
{
	one := model_panel_step(0, 1, true, false)
	claimed := model_panel_step(one, 2, true, false)
	refused := model_panel_step(claimed, 4, true, false)
	two := model_panel_step(refused, 1, true, false)
	return model_panel_ready(true, false, false, 0, refused)
		&& model_panel_step(two, 2, same, false) == 2
}

fn model_panel_frozen(success bool) bool
	ensures
		result == !success
{
	started := model_panel_step(0, 1, true, true)
	claim := model_panel_step(started, 2, true, true)
	done := model_panel_step(claim, if success { 3 } else { 4 }, true, true)
	return !model_panel_ready(true, false, true, started, 0)
		&& !model_panel_ready(true, false, true, claim, 0)
		&& model_panel_ready(true, false, true, done, 0)
}

fn model_panel_retired(current int, present bool) bool
	ensures
		result == (current == 1 && present)
{
	previous := model_panel_epoch(0, 0, true, false)
	return previous && model_panel_epoch(1, current, false, present)
}
