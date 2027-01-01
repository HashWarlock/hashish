module roomlocale

import hashish.internal.contracts
import math
import strconv
import time

struct NativeFormats {
	date    map[string]DateStyle
	days    []string
	lists   map[string][]string
	numbers map[string]NumberStyle
	edges   []int
}

struct DateStyle {
	pattern []string
	months  []string
	periods []string
}

struct NumberStyle {
	affixes [][]string
	powers  []int
	units   [][]string
}

fn (a LocalValues) decimal(n f64) string {
	if math.trunc(n) == n { return i64(n).str() }
	return strconv.f64_to_str_l(n)
}

fn (a LocalValues) stamp(i int, style string) !string {
	kind := match style {
		'backup.WHEN', 'coding.WHEN', 'providers.REFRESHED', 'radius.MOMENT', 'things-page.UNTIL' { 'since' }
		'backup.CLOCK', 'things-page.SHORT_TIME' { 'short' }
		'chrome.USED' { 'used' }
		'chrome.DAY' { 'medium' }
		'coding.ELEVATED_UNTIL' { 'elevated' }
		'debug.CLOCK' { 'seconds' }
		'debug.MOMENT' { 'moment' }
		'sign-in.UNTIL' { 'time' }
		'transcript.WEEKDAY' { 'wd' }
		'transcript.CLOCK', 'time' { 'clock' }
		'transcript.DAY', 'date' { 'md' }
		'transcript.DAY_IN_YEAR', 'year' { 'year' }
		else { return error('Unknown date style') }
	}
	value := a.args[i]
	millis := if value is string { time.parse_rfc3339(value)!.unix_milli() } else { i64(a.num(i)!) }
	if !contracts.surface_timestamp(millis) { return error('Invalid message time') }
	t := time.unix_milli(millis)
	d := a.formats.date[kind] or { return error('Missing date format') }
	mut text := ''
	for part in d.pattern {
		text += match part {
			'year4' { t.year.str() }
			'year2' { '${t.year % 100:02}' }
			'month' { d.months[t.month - 1] }
			'weekday' { a.formats.days[t.day_of_week() - 1] }
			'day1' { t.day.str() }
			'day2' { '${t.day:02}' }
			'hourh121' { contracts.surface_hour(t.hour).str() }
			'hourh231' { t.hour.str() }
			'hourh232' { '${t.hour:02}' }
			'minute' { '${t.minute:02}' }
			'second' { '${t.second:02}' }
			'dayPeriod' { d.periods[t.hour] }
			else {
				if !part.starts_with('=') { return error('Unknown date part') }
				// ICU's format() uses a normal space at the AM/PM boundary.
				part[1..].replace('\u202f', ' ')
			}
		}
	}
	return text
}

fn (a LocalValues) separated(edge rune) bool {
	// Pi tests a single UTF-16 code unit, including a surrogate at
	// either edge. Both surrogate ranges have the same spacing.
	n := if edge > 65535 { 55296 } else { int(edge) }
	ranges := a.formats.edges
	for i := 0; i + 1 < ranges.len; i += 2 {
		if n < ranges[i] { return false }
		if n <= ranges[i + 1] { return true }
	}
	return false
}

fn (a LocalValues) space(value string, left bool, right bool) string {
	if value == '' { return '' }
	points := value.runes()
	before := if left && a.separated(points[0]) { ' ' } else { '' }
	after := if right && a.separated(points.last()) { ' ' } else { '' }
	return before + value + after
}

fn (a LocalValues) entry(i int, position int) !string {
	names := a.items(i)!
	return names[position] or { return error('Missing message list entry') }
}

fn (a LocalValues) reason(i int) string {
	why := a.text(i)
	cjk := a.locale in ['ja', 'zh-Hans', 'zh-Hant']
	if why.ends_with('.') || why.ends_with('!') || why.ends_with('?') || (cjk
		&& (why.ends_with('。') || why.ends_with('！') || why.ends_with('？'))) {
		return why
	}
	return why + if cjk { '。' } else { '.' }
}

fn (a LocalValues) joined(i int, units bool) !string {
	return a.combine(a.items(i)!, units)!
}

fn (a LocalValues) combine(names []string, units bool) !string {
	if names.len < 2 { return names.join('') }
	kind := if units { 'unit' } else { 'conjunction' }
	pattern := a.formats.lists[kind] or { return error('Missing list format') }
	mut last := if names.len == 2 { pattern[0] } else { pattern[3] }
	if !units && a.locale == 'es' {
		word := names.last().to_lower()
		if word.starts_with('i') || (word.starts_with('hi') && !word.starts_with('hia')
			&& !word.starts_with('hie')) { last = ' e ' }
	}
	mut parts := [names[0]]
	for j in 1 .. names.len {
		parts << if j == names.len - 1 { last } else if j == 1 { pattern[1] } else { pattern[2] }
		parts << names[j]
	}
	return parts.join('')
}

fn (a LocalValues) excluded() !string {
	names := a.items(0)!
	limit := a.text(1)
	if names.len * limit.len > 4096 { return error('Exclusion message too long') }
	mut reasons := []string{cap: names.len}
	for name in names {
		reasons << match a.locale {
			'de' { '${name} ist größer als ${limit}' }
			'es' { '${name} supera ${limit}' }
			'fr' { '${name} dépasse ${limit}' }
			'ja' { '${name}は${limit}を超えています' }
			'ko' { '${name}이(가) ${limit}보다 큽니다' }
			'zh-Hans' { a.space(name, false, true) + '超过 ${limit}' }
			'zh-Hant' { a.space(name, false, true) + '超過 ${limit}' }
			else { '${name} is larger than ${limit}' }
		}
	}
	return match a.locale {
		'zh-Hans', 'zh-Hant' { reasons.join('；') }
		'ja' { reasons.join('、') }
		'ko' { reasons.join(', ') }
		else { a.combine(reasons, false)! }
	}
}
