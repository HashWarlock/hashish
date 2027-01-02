module contracts

fn theme_invalid(value int) bool
	ensures
		result
{
	if value >= 0 && value < 16777216 { return true }
	return !theme_color(value)
}

fn theme_late(a i64, b i64) bool
	ensures
		result
{
	return !theme_accept(false, true, a, b) && !theme_accept(true, false, a, b)
		&& !theme_accept(true, true, a, a)
}

fn theme_one_way(a i64, b i64) bool
	ensures
		result
{
	return !theme_accept(true, true, a, b) || !theme_accept(true, true, b, a)
}

fn theme_direction(white bool, black bool, bright bool, prefer bool) bool
	ensures
		result
{
	if white || black { return true }
	return theme_dark(true, bright, white, black, prefer) == prefer
}

fn theme_text_floor(visible bool, selected bool, extreme bool) bool
	ensures
		result
{
	if visible && selected { return true }
	return theme_repair(visible, selected, extreme) > 0
		&& !theme_publish(true, true, true, visible, selected)
}

fn theme_read_only(usable bool, dark bool) bool
	ensures
		result
{
	return !theme_publish(true, false, usable, true, true)
		&& theme_notice(true, false, true, true, true, dark) == 0
}

fn theme_drop(dark bool) bool
	ensures
		result
{
	return theme_notice(true, true, false, true, true, dark) == 0
		&& theme_notice(true, true, true, false, true, dark) == 0
		&& theme_notice(true, true, true, true, false, dark) == 0
}

fn theme_switch() bool
	ensures
		result
{
	return theme_notice(true, true, true, true, true, true) == 1
		&& theme_notice(true, true, true, true, true, false) == 2
}
