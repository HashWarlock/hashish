module chord

// Chord surfaces/format.ts, see docs/vroom/PI-LICENSE. The native profile
// uses short Gregorian UTC dates, short times and default decimal grouping.
// Explicit locale arguments keep nested and concurrent renders independent.
import hashish.internal.contracts
import math
import strconv
import strings
import time

fn format_region(locale string) !string {
	// Language.formats is usually already canonical. Avoid parsing it twice.
	if region := known_region(locale) { return region }
	tag := canonical_locale(locale) or { return error('Invalid format locale') }
	return known_region(tag) or { return error('Unsupported format locale') }
}

fn known_region(tag string) ?string {
	return match tag {
		'en', 'en-US' { 'en-US' }
		'en-IN', 'en-GB', 'de-AT', 'de-CH' { tag }
		'de', 'de-DE' { 'de' }
		'fr', 'fr-FR' { 'fr' }
		'es', 'es-ES' { 'es' }
		'pt', 'pt-BR' { 'pt' }
		'ja', 'ja-JP' { 'ja' }
		'ko', 'ko-KR' { 'ko' }
		'zh', 'zh-Hans', 'zh-Hans-CN', 'zh-CN' { 'zh' }
		'zh-TW', 'zh-Hant', 'zh-Hant-TW' { 'zh-TW' }
		else { return none }
	}
}

// Round the shortest decimal spelling, including exact half increments.
// Multiplying the binary float by 1000 first can round the wrong way.
pub fn format_number(locale string, value f64) !string {
	region := format_region(locale)!
	if math.is_nan(value) || math.is_inf(value, 0) || math.abs(value) > 9007199254740991.0 {
		return error('Invalid number')
	}
	group := match region {
		'de', 'es', 'pt' { '.' }
		'de-AT' { '\u00a0' }
		'de-CH' { "'" }
		'fr' { '\u202f' }
		else { ',' }
	}
	decimal := if region in ['de', 'de-AT', 'fr', 'es', 'pt'] { ',' } else { '.' }
	// Whole numbers need no fractional conversion.
	// Values smaller than half the last displayed digit round to signed zero.
	magnitude := math.abs(value)
	if magnitude < 0.0005 {
		return if math.signbit(value) { '-0' } else { '0' }
	}
	mut integral := i64(magnitude)
	mut fraction := 0
	if magnitude > f64(integral) {
		// Inspect only the first four decimal digits. In particular do not
		// multiply by 1000 in binary before deciding a half increment.
		spelling := strconv.f64_to_str_l(magnitude)
		point := spelling.index_u8(`.`)
		if point < 0 { return error('Invalid decimal representation') }
		for i in 1 .. 5 {
			digit := if point + i < spelling.len { int(spelling[point + i]) - int(`0`) } else { 0 }
			fraction = contracts.surface_digit(fraction, digit)
			if fraction < 0 { return error('Invalid decimal digit') }
		}
		fraction = contracts.surface_thousandths(fraction)
		integral = contracts.surface_carry(integral, fraction)
		if integral < 0 { return error('Invalid rounded number') }
		if fraction == 1000 { fraction = 0 }
	}
	whole := integral.str()
	mut buf := strings.new_builder(40)
	if math.signbit(value) { buf.write_u8(`-`) }
	for i, digit in whole {
		left := whole.len - i
		sep := if region == 'en-IN' { left >= 3 && left % 2 == 1 } else { left % 3 == 0 }
		if i > 0 && sep && !(region == 'es' && whole.len == 4) { buf.write_string(group) }
		buf.write_u8(digit)
	}
	if fraction != 0 {
		buf.write_string(decimal)
		buf.write_string('${fraction:03}'.trim_right('0'))
	}
	return buf.str()
}

pub fn format_date(locale string, millis i64) !string {
	region := format_region(locale)!
	if !contracts.surface_timestamp(millis) { return error('Invalid timestamp') }
	stamp := time.unix_milli(millis)
	y, m, d := stamp.year, stamp.month, stamp.day
	yy := '${y % 100:02}'
	return match region {
		'en-US' { '${m}/${d}/${yy}' }
		'en-IN' { '${d:02}/${m:02}/${yy}' }
		'de', 'de-AT', 'de-CH' { '${d:02}.${m:02}.${yy}' }
		'es' { '${d}/${m}/${yy}' }
		'ja' { '${y}/${m:02}/${d:02}' }
		'ko' { '${yy}. ${m}. ${d}.' }
		'zh', 'zh-TW' { '${y}/${m}/${d}' }
		else { '${d:02}/${m:02}/${y}' }
	}
}

pub fn format_time(locale string, millis i64) !string {
	region := format_region(locale)!
	if !contracts.surface_timestamp(millis) { return error('Invalid timestamp') }
	stamp := time.unix_milli(millis)
	h := stamp.hour
	minute := '${stamp.minute:02}'
	twelve := '${contracts.surface_hour(h)}:${minute}'
	return match region {
		'en-US' { twelve + if h < 12 { ' AM' } else { ' PM' } }
		'en-IN' { twelve + if h < 12 { ' am' } else { ' pm' } }
		'ko' {
			if h < 12 { '오전 ' + twelve } else { '오후 ' + twelve }
		}
		'zh-TW' {
			period := match h {
				0...4 { '凌晨' }
				5...7 { '清晨' }
				8...11 { '上午' }
				12 { '中午' }
				13...18 { '下午' }
				else { '晚上' }
			}
			period + twelve
		}
		'es', 'ja' { '${h}:${minute}' }
		else { '${h:02}:${minute}' }
	}
}
