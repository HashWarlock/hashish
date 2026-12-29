module contracts

fn edit_text_commit(own bool, position int, size int, boundary bool, units int, bytes int,
	prevented bool) int
	ensures
		own || result == 0
		boundary || result == 0
		!prevented || result != 2
		result != 2 || (position >= 0 && position <= size && units >= 0 && position + units <= bytes)
{
	point := edit_point(false, 0, 1, position, size, true, boundary)
	caret := edit_caret(position, units, bytes, 1)
	return edit_delivery(true, true, own, point && caret >= 0, prevented)
}

fn edit_child_commit(count int, start int, finish int, bytes int, units int) int
	ensures
		result < 0 || (start >= 0 && finish >= start && finish <= count && count <= 256)
		result < 0 || (result == units && units <= 4096 && count - (finish - start) < 256)
		count != 256 || start != finish || result < 0
{
	left := edit_point(true, -1, count, start, 0, false, true)
	right := edit_point(true, -1, count, finish, 0, false, true)
	if !left || !right || !edit_range(false, 0, 0, start, finish, count) { return -1 }
	return edit_caret(0, units, bytes, count - (finish - start) + 1)
}

fn edit_cancel_path(live bool, selected bool, own bool, valid bool, cancel bool) int
	ensures
		(result == 2) == (live && selected && own && valid && !cancel)
		!cancel || result <= 1
		selected || result == 0
{
	first := edit_delivery(live, selected, own, valid, false)
	if first == 0 { return 0 }
	return edit_delivery(live, selected, own, valid, cancel)
}
