module contracts

// 0 reject, 1 use the approved cached implementation, 2 join the
// matching build, 3 own a new build. No failed build is reusable.
pub fn fixture_facet_start(open bool, approved bool, same bool, cached bool, pending bool) int
	ensures
		result >= 0 && result <= 3
		(result > 0) == (open && approved && same)
		(result == 1) == (open && approved && same && cached)
		(result == 2) == (open && approved && same && !cached && pending)
		(result == 3) == (open && approved && same && !cached && !pending)
{
	if !open || !approved || !same { return 0 }
	if cached { return 1 }
	if pending { return 2 }
	return 3
}

pub fn fixture_facet_release(open bool, approved bool, same bool, valid bool, worker bool,
	factory bool) bool
	ensures
		result == (open && approved && same && valid && worker == factory)
		!result || (same && valid)
		!worker || !result || factory
		!result || open
{
	if !open || !approved || !same || !valid { return false }
	return worker == factory
}

// A binary asset can contain any bytes. V sources and manifest data
// must be text. Charge a new path once, after reading the whole file.
pub fn fixture_input_budget(count int, left int, bytes int, text bool, valid bool) int
	ensures
		result == -1 || (result >= 0 && result <= left && result <= 4194304)
		(result >= 0) == (count >= 0 && count < 512 && left >= 0 && left <= 4194304
			&& bytes >= 0 && bytes <= 65536 && bytes <= left && (!text || valid))
		result < 0 || result + bytes == left
		count < 512 || result < 0
		!text || valid || result < 0
{
	if count < 0 || count >= 512 || left < 0 || left > 4194304 || bytes < 0
		|| bytes > 65536 || bytes > left || (text && !valid) {
		return -1
	}
	return left - bytes
}

// The final audit only examines kept inputs. Leave installed packages
// to the install step, as Chord's changedInputs does.
pub fn fixture_input_changed(installed bool, readable bool, same bool) bool
	ensures
		result == (!installed && (!readable || !same))
		!installed || !result
		installed || readable || result
{
	if installed { return false }
	return !readable || !same
}
