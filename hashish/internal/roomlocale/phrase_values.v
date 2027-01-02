module roomlocale

import hashish.internal.chord
import hashish.internal.contracts
import json2
import math
import strconv
import time

struct PhraseValues {
	locale string
	args   []json2.Any
}

const max_figure = 9007199254740991.0

fn (a PhraseValues) empty(i int) bool {
	return a.args[i] is json2.Null
}

fn (a PhraseValues) text(i int) string {
	value := a.args[i]
	if value is f64 || value is f32 {
		n := value.f64()
		if math.abs(n) <= max_figure && n == math.trunc(n) { return i64(n).str() }
		return strconv.f64_to_str_l(n)
	}
	return value.str()
}

fn (a PhraseValues) truth(i int) bool {
	value := a.args[i]
	return match value {
		bool { value }
		json2.Null { false }
		string { value.len > 0 }
		else { value.f64() != 0 }
	}
}

fn (a PhraseValues) num(i int) !f64 {
	value := a.args[i]
	match value {
		string, bool, json2.Null, []json2.Any, map[string]json2.Any, time.Time {
			return error('Expected a number')
		}
		else {}
	}
	n := value.f64()
	if math.is_nan(n) || math.abs(n) > max_figure { return error('Invalid number') }
	return n
}

fn (a PhraseValues) number(value f64) !string {
	return chord.format_number(a.locale, value)!
}

fn (a PhraseValues) sentence(i int) string {
	why := a.text(i)
	return if why.ends_with('.') || why.ends_with('!') || why.ends_with('?') { why } else { why + '.' }
}

fn (a PhraseValues) items(i int) ![]string {
	value := a.args[i]
	if value !is []json2.Any { return error('Expected a text list') }
	mut names := []string{cap: value.len}
	for item in value {
		if item !is string { return error('Expected text') }
		names << item
	}
	return names
}

// The English source uses a conjunction list even if the reader's numbers
// follow a different locale.
fn conjunction(names []string) string {
	if names.len <= 2 { return names.join(' and ') }
	return names[..names.len - 1].join(', ') + ', and ' + names.last()
}

fn (a PhraseValues) list(i int) !string {
	return conjunction(a.items(i)!)
}

fn (a PhraseValues) first(i int) !string {
	names := a.items(i)!
	return names[0] or { return error('Expected a nonempty list') }
}

fn (a PhraseValues) exclusions() !string {
	names := a.items(0)!
	reason := ' is larger than ' + a.text(1)
	if names.len * reason.len > 4096 { return error('Exclusion list too long') }
	return conjunction(names.map(it + reason))
}

fn (a PhraseValues) duration(milliseconds bool) !string {
	v := a.num(0)!
	if v < 0 { return error('Invalid duration') }
	if milliseconds && v < 1000 { return i64(math.round(v)).str() + 'ms' }
	raw := i64(v)
	if milliseconds && raw < 10000 { return '${raw / 1000}.${raw / 100 % 10}s' }
	seconds := if milliseconds { raw / 1000 } else { raw }
	if seconds < 60 { return if milliseconds { '${seconds}s' } else { a.text(0) + 's' } }
	return '${seconds / 60}m ${seconds % 60:02}s'
}

const phrase_months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
const phrase_days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday']

fn (a PhraseValues) date(i int, style string) !string {
	value := a.args[i]
	millis := if value is string { time.parse_rfc3339(value)!.unix_milli() } else { i64(a.num(i)!) }
	if !contracts.surface_timestamp(millis) { return error('Invalid catalog timestamp') }
	stamp := time.unix_milli(millis)
	day := '${phrase_months[stamp.month - 1]} ${stamp.day}'
	full := '${day}, ${stamp.year}'
	return match style {
		'transcript.CLOCK' { '${stamp.hour:02}:${stamp.minute:02}' }
		'transcript.WEEKDAY' { phrase_days[stamp.day_of_week() - 1] }
		'transcript.DAY' { day }
		'transcript.DAY_IN_YEAR', 'chrome.DAY' { full }
		'chrome.USED' { day + ', ' + chord.format_time(a.locale, millis)! }
		'backup.WHEN', 'radius.MOMENT' { full + ', ' + chord.format_time(a.locale, millis)! }
		'backup.CLOCK', 'sign-in.UNTIL' { chord.format_time(a.locale, millis)! }
		else { return error('Unknown time format') }
	}
}
