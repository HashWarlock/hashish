module contracts

// A parent offset counts children. A text offset counts UTF-16 code
// units and must never split a surrogate pair.
pub fn edit_point(parent bool, index int, count int, position int, width int, text bool,
	boundary bool) bool
	ensures
		result == (count >= 0 && count <= 256 && position >= 0
			&& ((parent && index == -1 && position <= count)
			|| (!parent && index >= 0 && index < count && text && boundary
			&& position <= width && width <= 65536)))
		!result || position >= 0
		!result || !parent || (index == -1 && position <= count)
		!result || parent || (text && boundary && index >= 0 && index < count)
{
	if count < 0 || count > 256 || position < 0 { return false }
	if parent { return index == -1 && position <= count }
	return index >= 0 && index < count && text && boundary && position <= width && width <= 65536
}

// For a multi-node range, the left partial text stays before the
// replacement, the right partial text after it. The two cuts index
// the whole children consumed by the edit.
pub fn edit_range(same_text bool, start int, finish int, left int, right int, count int) bool
	ensures
		result == (count >= 0 && count <= 256 && ((same_text && start >= 0
			&& start <= finish && finish <= 65536)
			|| (!same_text && left >= 0 && left <= right && right <= count)))
		!result || !same_text || start <= finish
		!result || same_text || (left >= 0 && left <= right && right <= count)
{
	if count < 0 || count > 256 { return false }
	if same_text { return start >= 0 && start <= finish && finish <= 65536 }
	return left >= 0 && left <= right && right <= count
}

// 0 refuses before dispatch, 1 reports only beforeinput, 2 commits
// the whole edit followed by input. There are no key events.
pub fn edit_delivery(active bool, selected bool, own bool, valid bool, prevented bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!active || !selected || !own || !valid)
		(result == 1) == (active && selected && own && valid && prevented)
		(result == 2) == (active && selected && own && valid && !prevented)
		own || result == 0
		!prevented || result < 2
{
	if !active || !selected || !own || !valid { return 0 }
	if prevented { return 1 }
	return 2
}

pub fn edit_caret(base int, units int, bytes int, nodes int) int
	ensures
		result == -1 || (result >= 0 && result <= 65536)
		(result >= 0) == (base >= 0 && base <= 65536 && units >= 0 && units <= 4096
			&& bytes >= 0 && bytes <= 65536 && nodes >= 1 && nodes <= 256
			&& base + units <= bytes)
		result < 0 || result == base + units
{
	if base < 0 || base > 65536 || units < 0 || units > 4096
		|| bytes < 0 || bytes > 65536 || nodes < 1 || nodes > 256 { return -1 }
	if base + units > bytes { return -1 }
	return base + units
}
