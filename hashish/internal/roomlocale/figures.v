module roomlocale

// Pi's VCS and transcript number options. Shift the decimal point on
// the shortest spelling so binary multiplication cannot move a tie.
import hashish.internal.contracts
import strconv

struct Magnitude {
	digits string
	point  int
}

fn magnitude(value f64) !Magnitude {
	if value < 0 || value > max_figure { return error('Invalid magnitude') }
	spelling := strconv.f64_to_str_l(value)
	parts := spelling.split('.')
	digits := parts.join('')
	trimmed := digits.trim_left('0')
	if trimmed.len == 0 {
		if value != 0 { return error('Amount too small') }
		return Magnitude{'0', 1}
	}
	return Magnitude{trimmed, parts[0].len - (digits.len - trimmed.len)}
}

fn (m Magnitude) shift(places int) Magnitude {
	if m.digits == '0' { return m }
	return Magnitude{m.digits, m.point + places}
}

// Limit both fraction and precision when lessPrecision is requested.
fn (m Magnitude) rounded(places int, precision int) !Magnitude {
	mut keep := m.point + places
	if precision > 0 && keep > precision { keep = precision }
	if keep >= m.digits.len { return m }
	if keep < 0 { return Magnitude{'0', 1} }
	prefix := if keep == 0 { i64(0) } else { m.digits[..keep].i64() }
	unit := contracts.catalog_round(prefix, int(m.digits[keep]) - int(`0`))
	if unit < 0 { return error('Invalid rounded magnitude') }
	if unit == 0 { return Magnitude{'0', 1} }
	digits := unit.str()
	return Magnitude{digits, m.point + digits.len - keep}
}

fn (m Magnitude) display(a PhraseValues, pad int, grouping int) !string {
	mut whole := '0'
	mut fraction := ''
	if m.point <= 0 {
		fraction = '0'.repeat(-m.point) + m.digits
	} else if m.point >= m.digits.len {
		whole = m.digits + '0'.repeat(m.point - m.digits.len)
	} else {
		whole = m.digits[..m.point]
		fraction = m.digits[m.point..]
	}
	if grouping > 0 && whole.len >= grouping {
		whole = a.number(whole.f64())!
	}
	fraction = fraction.trim_right('0')
	if pad > fraction.len { fraction += '0'.repeat(pad - fraction.len) }
	if fraction == '' { return whole }
	return whole + (if a.german() || a.locale in ['es', 'fr'] { ',' } else { '.' }) + fraction
}

fn (a PhraseValues) german() bool {
	return a.locale in ['de', 'de-DE', 'de-AT']
}

fn (a PhraseValues) compact(m Magnitude, tokens bool) !string {
	units := if a.german() {
		['', '', '\u00a0Mio.', '\u00a0Mrd.', '\u00a0Bio.']
	} else {
		['', 'K', 'M', 'B', 'T']
	}
	mut scale := 0
	precision := if tokens { 3 } else { 0 }
	mut value := m.rounded(1, precision)!
	for i in 1 .. units.len {
		if units[i] == '' { continue }
		if value.point + 3 * scale <= 3 * i { break }
		value = m.shift(-3 * i).rounded(1, precision)!
		scale = i
	}
	return value.display(a, 0, 5)! + units[scale]
}

fn (a PhraseValues) figure(i int, option string) !string {
	n := a.num(i)!
	m := magnitude(n)!
	if option == 'SHORT' { return m.rounded(1, 3)!.display(a, 0, 0)! }
	if option == 'TOKENS' { return a.compact(m, true)! }
	if option == 'PERCENT' {
		value := m.shift(2).rounded(0, 0)!.display(a, 0, 4)!
		return value + if a.german() { '\u00a0%' } else { '%' }
	}
	number := match option {
		'EXACT' {
			if n > 0 && n < 1 {
				m.rounded(20, 2)!.display(a, 0, 4)!
			} else {
				m.rounded(2, 0)!.display(a, 2, 4)!
			}
		}
		'CENTS' { m.rounded(2, 0)!.display(a, 2, 4)! }
		'DOLLARS' { m.rounded(0, 0)!.display(a, 0, 4)! }
		'KILODOLLARS' { a.compact(m, false)! }
		else { return error('Unknown number format') }
	}
	return if a.german() { number + '\u00a0\$' } else { '\$' + number }
}

fn (a PhraseValues) bytes(i int) !string {
	n := a.num(i)!
	m := magnitude(n)!
	units := ['bytes', 'kB', 'MB', 'GB', 'TB']
	mut scale := 0
	for scale < units.len - 1 && m.point > 3 * (scale + 1) { scale++ }
	value := m.shift(-3 * scale).rounded(1, 0)!.display(a, 0, 4)!
	unit := if scale == 0 && a.german() { 'Byte' } else if scale == 0 && value == '1' {
		'byte'
	} else {
		units[scale]
	}
	return value + ' ' + unit
}
