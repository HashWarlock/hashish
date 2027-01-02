module contracts

// 0 for an empty selection, 1 for an ordinary list, 2 for the picker,
// 3 for a retained single file. A path never survives a range switch.
pub fn git_visible_mode(files int, picked bool, nested bool, same_range bool) int
	ensures
		(result == 3) == (files >= 0 && files <= 3000 && same_range && picked && (nested || files > 100))
		(result == 2) == (files > 100 && files <= 3000 && (!same_range || !picked))
		(result == 1) == (files > 0 && files <= 100 && (!picked || !nested || !same_range))
		result >= 0 && result <= 3
{
	if files < 0 || files > 3000 { return 0 }
	if picked && same_range && (nested || files > 100) { return 3 }
	if files > 100 { return 2 }
	if files > 0 { return 1 }
	return 0
}

pub fn git_expanded(added int, removed int, picked bool) bool
	ensures
		result == (added >= 0 && removed >= 0 && (picked || (added <= 2000 && removed <= 2000 - added)))
{
	if added < 0 || removed < 0 { return false }
	return picked || (added <= 2000 && removed <= 2000 - added)
}

// A refresh permits typing into an existing editor on the same range.
// A save also needs current, complete, matching content.
pub fn git_form_mode(same bool, reading bool, attached bool, complete bool, saving bool) int
	ensures
		(result == 0) == !same
		(result == 2) == (same && !reading && attached && complete && !saving)
		result >= 0 && result <= 2
		!reading || result != 2
		attached || result != 2
{
	if !same { return 0 }
	if reading || !attached || !complete || saving { return 1 }
	return 2
}

// A save belongs to a single opening of a form. A read belongs to a
// single request in a single generation.
pub fn git_accept_event(current int, generation int, expected int, answer int) bool
	ensures
		result == (current > 0 && current == generation && expected > 0 && expected == answer)
		current == generation || !result
		expected == answer || !result
{
	return current > 0 && current == generation && expected > 0 && expected == answer
}

pub fn git_context_offer(modified bool, renamed bool, binary bool, mode_only bool) bool
	ensures
		result == ((modified || renamed) && !binary && !mode_only)
{
	return (modified || renamed) && !binary && !mode_only
}
