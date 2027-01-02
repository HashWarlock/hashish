module contracts

// Pi quote-text.ts and steps-route.ts. A marker never opens a quote on
// the line that closes a code fence, even if it changes the fence state.
pub fn transcript_fence(open int, marker int, same bool, bare bool) int
	ensures
		result >= 0
		!(open < 3 && marker < 3) || result == 0
		!(open < 3 && marker >= 3) || result == marker
		!(open >= 3 && same && bare && marker >= open) || result == 0
		!(open >= 3 && (!same || !bare || marker < open)) || result == open
{
	if open < 3 {
		if marker >= 3 { return marker }
		return 0
	}
	if same && bare && marker >= open { return 0 }
	return open
}

pub fn transcript_quoted(fence int, marker int, indent int, arrow bool) bool
	ensures
		result == (fence == 0 && marker == 0 && indent >= 0 && indent <= 3 && arrow)
{
	return fence == 0 && marker == 0 && indent >= 0 && indent <= 3 && arrow
}

pub fn transcript_route(count int, digits int, canonical bool, run bool, step bool) bool
	ensures
		result == (count == 0 || ((count == 2 || (count == 3 && step))
			&& digits > 0 && digits <= 20 && canonical && run))
{
	if count == 0 { return true }
	if digits < 1 || digits > 20 || !canonical || !run { return false }
	return count == 2 || (count == 3 && step)
}
