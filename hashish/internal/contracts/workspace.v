module contracts

// The host authenticates the person, checks product and room membership,
// binds a mount and supplies a short-lived grant. A read-only person must
// be inside a placed folder. Agent work is a separate permission.
pub fn workspace_admit(member bool, read bool, use_machine bool, inside bool,
	mention bool, work bool, context bool, now i64, until i64) bool
	ensures
		result == (member && now >= 0 && now < until && (use_machine || (read && inside))
			&& (!mention || (work && context)))
		use_machine || inside || !result
		!mention || work || !result
		now < until || !result
{
	if !member || now < 0 || now >= until { return false }
	if mention && (!work || !context) { return false }
	return use_machine || (read && inside)
}

// Any change of lease, active machine or provider invalidates the entire
// packet, even if both decisions would independently allow a read.
pub fn workspace_release(admitted bool, current bool, same bool, held i64, generation i64) bool
	ensures
		result == (admitted && current && same && held > 0 && held == generation)
		current || !result
		held == generation || !result
{
	return admitted && current && same && held > 0 && generation == held
}

pub fn workspace_dispatch(sending bool, model bool, image bool, vision bool, remaining int) bool
	ensures
		result == ((!sending || model) && (!image || (vision && remaining > 0 && remaining <= 4)))
		!sending || model || !result
		!image || vision || !result
{
	if sending && !model { return false }
	return !image || (vision && remaining > 0 && remaining <= 4)
}

// 0 is a fixed-size description, 1 is UTF-8 text and 2 is one complete
// image. A recognised image never falls back to text on a budget miss.
pub fn workspace_format(size i64, image bool, allowed bool, text bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (image && allowed && size >= 3 && size <= 20971520)
		(result == 1) == (!image && text && size >= 0)
		!image || result != 1
{
	if image {
		if size >= 3 && size <= 20971520 && allowed { return 2 }
		return 0
	}
	if text && size >= 0 { return 1 }
	return 0
}

pub fn workspace_text(size i64, valid bool) bool
	ensures
		result == (valid && size >= 0 && size <= 1048576)
{
	return valid && size >= 0 && size <= 1048576
}

pub fn workspace_shown(count int) int
	ensures
		result >= 0 && result <= 200
		count < 0 || result <= count
		count < 0 || count > 200 || result == count
		count <= 200 || result == 200
{
	if count <= 0 { return 0 }
	if count > 200 { return 200 }
	return count
}

pub fn workspace_limits(count int, bytes int, lines int, images int) bool
	ensures
		result == (count >= 1 && count <= 20 && bytes >= 1 && bytes <= 51200
			&& lines >= 1 && lines <= 2000 && images >= 0 && images <= 4)
{
	return count >= 1 && count <= 20 && bytes >= 1 && bytes <= 51200
		&& lines >= 1 && lines <= 2000 && images >= 0 && images <= 4
}

// A document reserves the first line for the heading. Every subsequent
// complete line costs one LF plus its UTF-8 bytes. Avoid adding to an
// untrusted byte count before checking the bound.
pub fn workspace_line(remaining int, lines int, width int) bool
	ensures
		result == (remaining > width && width >= 0 && lines > 0)
		!result || width < remaining
{
	if lines <= 0 || width < 0 { return false }
	return width < remaining
}
