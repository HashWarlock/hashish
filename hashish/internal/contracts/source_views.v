module contracts

// Never treat a registry read failure as a missing preference.
pub fn settings_source(user_known bool, system_known bool, granted bool, user bool, system bool) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == (!granted || !user_known || !system_known)
		(result == 1) == (granted && user_known && system_known && user)
		(result == 2) == (granted && user_known && system_known && !user && system)
		result != 0 || (!user && !system)
{
	if !granted || !user_known || !system_known { return -1 }
	if user { return 1 }
	if system { return 2 }
	return 0
}

pub fn settings_start(name string) bool
	ensures
		result == (name == 'HOME' || name == 'USER' || name == 'LOGNAME' || name == 'SHELL'
			|| name == 'PATH' || name == 'TERM' || name == 'LANG' || name == 'TMPDIR'
			|| name == 'ZDOTDIR' || name == 'XDG_CONFIG_HOME')
{
	return name == 'HOME' || name == 'USER' || name == 'LOGNAME' || name == 'SHELL'
		|| name == 'PATH' || name == 'TERM' || name == 'LANG' || name == 'TMPDIR'
		|| name == 'ZDOTDIR' || name == 'XDG_CONFIG_HOME'
}

// Same side, then exact line unless the quote no longer matches.
// A failed positional match must not silently select a different text.
pub fn review_position(side bool, line bool, quoted bool, text bool) bool
	ensures
		result == (side && line && (!quoted || text))
		!quoted || text || !result
{
	return side && line && (!quoted || text)
}

pub fn review_patch(complete bool, size int, lines int) bool
	ensures
		result == (complete && size >= 0 && size <= 4194304 && lines >= 0 && lines <= 65536)
		complete || !result
{
	return complete && size >= 0 && size <= 4194304 && lines >= 0 && lines <= 65536
}

// A section-only guide must not answer its entire contents via h1
// when a child section is present. Inputs are UTF-16 offsets.
pub fn guide_end(whole bool, first bool, own int, span int, length int) int
	ensures
		(result == -1) == (own < 0 || own > span || span > length)
		result == -1 || (result >= own && result <= span && result <= length)
		result == -1 || whole || !first || span != length || result == own
		result == -1 || (!whole && first && span == length) || result == span
{
	if own < 0 || own > span || span > length { return -1 }
	if !whole && first && span == length { return own }
	return span
}

// No startup runs for an unsupported shell. A retry follows only an
// incomplete interactive attempt. Neither partial result is trusted.
pub fn settings_attempt(skip bool, first bool, retry bool) int
	ensures
		(result == 0) == skip
		(result == 1) == (!skip && first)
		(result == 2) == (!skip && !first && retry)
		(result == -1) == (!skip && !first && !retry)
		result >= -1 && result <= 2
{
	if skip { return 0 }
	if first { return 1 }
	if retry { return 2 }
	return -1
}

// A host confirms absence separately. A timeout or an ambiguous status
// must never expose a value from a less specific source.
pub fn settings_registry(completed bool, code int, missing bool) int
	ensures
		(result == 1) == (completed && code == 0)
		(result == 0) == (completed && code > 0 && missing)
		(result == -1) == (!completed || code < 0 || (code > 0 && !missing))
		result >= -1 && result <= 1
{
	if !completed || code < 0 { return -1 }
	if code == 0 { return 1 }
	if missing { return 0 }
	return -1
}
