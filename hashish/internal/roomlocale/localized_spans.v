module roomlocale

import hashish.internal.contracts
import math

fn (a LocalValues) span(style string) !string {
	value := a.num(0)!
	if value < 0 { return error('Negative duration') }
	if style == 'things-page.requestElevationLastedFor' { return a.elevation(value)! }
	raw := i64(value)
	trace := style == 'debug.duration'
	suffix := match a.locale {
		'en' {
			if trace { [' ms', ' s', ' min', ' h'] } else { ['ms', 's', 'm', 'h'] }
		}
		'fr' {
			if trace { [' ms', ' s', ' min', ' h'] } else { [' ms', ' s', ' min', ' h'] }
		}
		'ko' { ['ms', '초', '분', '시간'] }
		'ja' { ['ミリ秒', '秒', '分', '時間'] }
		'zh-Hans' { [' 毫秒', ' 秒', ' 分', ' 小时'] }
		'zh-Hant' { [' 毫秒', ' 秒', ' 分', ' 小時'] }
		else { [' ms', ' s', ' min', ' h'] }
	}
	gap := if a.locale == 'ja' { '' } else { ' ' }
	if trace {
		if raw < 1000 { return a.number(math.round(value))! + suffix[0] }
		if raw < 60000 { return a.number(math.round(value / 100) / 10)! + suffix[1] }
		return a.number(f64(raw / 60000))! + suffix[2] + gap +
			a.number(math.round(math.fmod(value, 60000) / 1000))! + suffix[1]
	}
	step := style == 'transcript.stepTime'
	if step && raw < 1000 { return i64(math.round(value)).str() + suffix[0] }
	if step && raw < 10000 {
		point := if a.locale in ['de', 'es', 'fr'] { ',' } else { '.' }
		return '${raw / 1000}${point}${raw / 100 % 10}' + suffix[1]
	}
	seconds := if step { raw / 1000 } else { raw }
	if seconds < 60 { return (if step { seconds.str() } else { a.text(0) }) + suffix[1] }
	if style == 'subagents.elapsed' && seconds >= 3600 {
		return (seconds / 3600).str() + suffix[3] + gap + '${seconds / 60 % 60:02}' + suffix[2]
	}
	return (seconds / 60).str() + suffix[2] + gap + '${seconds % 60:02}' + suffix[1]
}

fn (a LocalValues) elevation(minutes f64) !string {
	unit := contracts.catalog_span_unit(i64(minutes))
	i := match unit {
		1 { 0 }
		60 { 1 }
		1440 { 2 }
		10080 { 3 }
		else { return error('Invalid elevation duration') }
	}
	count := if unit == 1 { minutes } else { math.round(minutes / unit) }
	n := if a.locale in ['en', 'ja', 'zh-Hant'] { a.decimal(count) } else { a.number(count)! }
	return match a.locale {
		'de' {
			'für ' + if count == 1 { ['eine Minute', 'eine Stunde', 'einen Tag', 'eine Woche'][i] }
			else { n + ' ' + ['Minuten', 'Stunden', 'Tage', 'Wochen'][i] }
		}
		'es' {
			'durante ' + if count == 1 { ['un minuto', 'una hora', 'un día', 'una semana'][i] }
			else { n + ' ' + ['minutos', 'horas', 'días', 'semanas'][i] }
		}
		'fr' {
			'pendant ' + if count == 1 { ['une minute', 'une heure', 'un jour', 'une semaine'][i] }
			else { n + ' ' + ['minute', 'heure', 'jour', 'semaine'][i] + if count < 1 { '' } else { 's' } }
		}
		'ja' { n + ['分間', '時間', '日間', '週間'][i] }
		'ko' { n + ['분', '시간', '일', '주'][i] + ' 동안' }
		'zh-Hans' { '持续了 ' + n + ' ' + ['分钟', '小时', '天', '周'][i] }
		'zh-Hant' { '維持了 ' + n + ' ' + ['分鐘', '小時', '天', '週'][i] }
		else {
			'for ' + if count == 1 { ['a minute', 'an hour', 'a day', 'a week'][i] }
			else { n + ' ' + ['minutes', 'hours', 'days', 'weeks'][i] }
		}
	}
}
