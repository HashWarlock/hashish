module roomlocale

import math

fn (a LocalValues) decorate(unit string, value string) !string {
	style := a.formats.numbers[unit] or { return error('Missing localized unit') }
	kind := if value == '0' { 0 } else if value == '1' { 1 } else { 2 }
	pair := style.affixes[kind]
	return pair[0] + value + pair[1]
}

fn (a LocalValues) lifetime(i int) !string {
	seconds := a.num(i)!
	if seconds < 0 { return error('Negative lifetime') }
    if a.locale == 'ja' {
        if math.fmod(seconds, 3600) == 0 { return a.number(seconds / 3600)! + '時間' }
        if math.fmod(seconds, 60) == 0 { return a.number(seconds / 60)! + '分' }
        return a.number(seconds)! + '秒'
    }
	if math.fmod(seconds, 3600) == 0 { return a.decorate('hour', a.number(seconds / 3600)!)! }
	if math.fmod(seconds, 60) == 0 { return a.decorate('minute', a.number(seconds / 60)!)! }
	return a.decorate('second', a.number(seconds)!)!
}

fn (a LocalValues) storage(i int) !string {
	n := magnitude(a.num(i)!)!
	keys := ['byte', 'kilobyte', 'megabyte', 'gigabyte', 'terabyte']
	mut unit := 0
	for unit < keys.len - 1 && n.point > (unit + 1) * 3 { unit++ }
	value := n.shift(-3 * unit).rounded(1, 0)!.display(a.PhraseValues, 0, 4)!
	return a.decorate(keys[unit], value)!
}

fn (a LocalValues) abbreviated(m Magnitude, kind string, precision int) !string {
	table := a.formats.numbers[kind] or { return error('Missing compact notation') }
	mut selected := 0
	mut value := m.rounded(1, precision)!
	for i in 1 .. table.powers.len {
		scale := table.powers[i]
		// Spanish compact notation uses 1000 M through 9999 M.
		minimum := if a.locale == 'es' && scale == 9 && kind in ['cost', 'compact'] { 10 } else { scale }
		if value.point + table.powers[selected] <= minimum { break }
		value = m.shift(-scale).rounded(1, precision)!
		selected = i
	}
	pair := table.units[selected]
	return pair[0] + value.display(a.PhraseValues, 0, 5)! + pair[1]
}

fn (a LocalValues) amount(i int, style string) !string {
	n := a.num(i)!
	m := magnitude(n)!
	if style == 'SHORT' { return m.rounded(1, 3)!.display(a.PhraseValues, 0, 0)! }
	if style == 'PERCENT' {
		value := m.shift(2).rounded(0, 0)!.display(a.PhraseValues, 0, 4)!
		return a.decorate('percent', value)!
	}
	if style == 'DE_TOKENS' && n >= 1000 && n < 999500 {
		return m.shift(-3).rounded(1, 3)!.display(a.PhraseValues, 0, 4)! + ' Tsd.'
	}
	if style == 'DE_COST' && n < 999950 {
		return m.shift(-3).rounded(1, 0)!.display(a.PhraseValues, 0, 4)! + ' Tsd. \$'
	}
	match style {
		'DE_TOKENS', 'TOKENS' { return a.abbreviated(m, 'compact', 3)! }
		'DE_COST', 'KILODOLLARS' { return a.abbreviated(m, 'cost', 0)! }
		'EN_TOKENS' { return a.abbreviated(m, 'latin', 3)! }
		'EN_KILODOLLARS' { return a.abbreviated(m, 'dollars', 0)! }
		'EN_COMPACT' { return a.abbreviated(m, 'latin', 0)! }
		'COMPACT' { return a.abbreviated(m, 'compact', 0)! }
		else {}
	}
	value := match style {
		'EXACT' {
			if n > 0 && n < 1 { m.rounded(20, 2)!.display(a.PhraseValues, 0, 4)! }
			else { m.rounded(2, 0)!.display(a.PhraseValues, 2, 4)! }
		}
		'CENTS' { m.rounded(2, 0)!.display(a.PhraseValues, 2, 4)! }
		'DOLLARS' { m.rounded(0, 0)!.display(a.PhraseValues, 0, 4)! }
		'TRACE' { m.rounded(4, 0)!.display(a.PhraseValues, 2, 4)! }
		else { return error('Unknown localized amount') }
	}
	return a.decorate('usd', value)!
}
