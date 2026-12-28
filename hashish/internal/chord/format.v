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
	tag := canonical_locale(locale) or { return error('Invalid format locale') }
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
		else { return error('Unsupported format locale') }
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
	spelling := strconv.f64_to_str_l(math.abs(value))
	mut whole := spelling.all_before('.')
	part := if spelling.contains('.') { spelling.all_after('.') + '0000' } else { '0000' }
	mut fraction := part[..3].int()
	if part[3] >= `5` {
		fraction++
		if fraction == 1000 {
			whole = (whole.i64() + 1).str()
			fraction = 0
		}
	}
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
