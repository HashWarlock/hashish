module roomtranscript

// Pi plugins/transcript/figures.tsx (MIT, docs/vroom/PI-LICENSE).
// The browser mounts an escaped, aggregate-only detail on demand.
import encoding.html
import hashish.internal.contracts
import hashish.internal.model { FigureUsage, TranscriptFigures }
import json2

pub interface FigureWords {
	text(key string, args []json2.Any) !string
	cost_figure(amount f64) !string
}

pub struct FigureOptions {
pub:
	capacity       ?i64
	window_pending bool
	loading        bool
}

struct FigureLabels {
	words FigureWords
}

fn (l FigureLabels) t(key string, args ...json2.Any) !string {
	return html.escape(l.words.text(key, args)!)
}

fn (l FigureLabels) row(label string, value string) !string {
	return '<div><dt>' + l.t(label)! + '</dt><dd>' + value + '</dd></div>'
}

fn (l FigureLabels) section(name string, value string, rows string) !string {
	return '<section><h2>' + l.t(name)! + '</h2><strong data-figure-headline>' + value + '</strong><dl>' + rows + '</dl></section>'
}

fn (l FigureLabels) rate(u FigureUsage) !string {
	if rate := u.cache_rate() { return l.t('share', rate)! }
	return l.t('noFigure')!
}

fn (l FigureLabels) cache(last FigureUsage, spent FigureUsage) !string {
	rows := l.row('cacheRead', l.t('tokenCount', last.cache_read)!)! +
		l.row('cacheWritten', l.t('tokenCount', last.cache_write)!)! +
		l.row('cacheMissed', l.t('tokenCount', last.input)!)! +
		l.row('cacheConversation', l.rate(spent)!)!
	return l.section('cacheTitle', l.rate(last)!, rows)!
}

fn (l FigureLabels) cost(data TranscriptFigures, spent FigureUsage) !string {
	c := spent.cost
	last_cost := if last := data.last { l.t('money', last.cost.total)! } else { l.t('noFigure')! }
	rows := l.row('costInput', l.t('money', c.input)!)! +
		l.row('costOutput', l.t('money', c.output)!)! +
		l.row('costCacheRead', l.t('money', c.cache_read)!)! +
		l.row('costCacheWrite', l.t('money', c.cache_write)!)! +
		l.row('costLast', last_cost)!
	return l.section('costTitle', l.t('money', c.total)!, rows)!
}

fn figure_button(kind string, name string, meter string, text string, detail string) string {
	start := '<button type="button" data-figure="' + kind + '" aria-label="' + name + '"'
	if detail == '' {
		return start + ' disabled><span data-figure-loading aria-hidden="true">…</span></button>'
	}
	return start + ' aria-haspopup="dialog" aria-expanded="false">' + meter +
		'<span data-figure-value>' + text + '</span></button><template>' + detail + '</template>'
}

fn (l FigureLabels) context_button(data TranscriptFigures, options FigureOptions) !string {
	if options.loading || options.window_pending {
		return figure_button('context', l.t('contextName')!, '', '', '')
	}
	cap := options.capacity or { i64(0) }
	if (options.capacity != none && cap <= 0) || cap > 9007199254740991 {
		return error('Invalid model window')
	}
	tokens := data.context or { i64(-1) }
	if data.context != none && (tokens < 0 || tokens > 9007199254740991) {
		return error('Invalid context size')
	}
	size := if cap > 0 { json2.Any(cap) } else { json2.Any(json2.null) }
	known := tokens >= 0
	share := if cap > 0 && known {
		f64(if tokens < cap { tokens } else { cap }) / f64(cap)
	} else {
		0.0
	}
	semantic := match contracts.figure_pressure(tokens, cap) {
		1 { 'warning' }
		2 { 'negative' }
		else { 'neutral' }
	}
	meter := '<meter role="meter" aria-hidden="true" data-semantic="' + semantic + '" min="0" max="1" value="' + share.str() + '"></meter>'
	name := if known { l.t('contextFigureName', tokens, size)! } else { l.t('contextUnknownName')! }
	used := if known { l.t('tokenCount', tokens)! } else { l.t('noFigure')! }
	headline := if cap > 0 && known { l.t('contextShare', share)! } else { used }
	mut remaining := if cap > 0 && known {
		l.t('tokenCount', if cap > tokens { cap - tokens } else { i64(0) })!
	} else {
		l.t('noFigure')!
	}
	if cap > 0 { remaining += ' ' + l.t('contextOf', cap)! }
	rows := l.row('contextUsed', used)! + l.row('contextFree', remaining)!
	return figure_button('context', name, meter, used + l.t('contextSize', size)!, l.section('contextName', headline, rows)!)
}

// Host wraps these controls in [data-composer-figures] inside an inline
// size container and binds VroomReader.bindFigures to that stable element.
pub fn figure_bar(data TranscriptFigures, options FigureOptions, words FigureWords) !string {
	l := FigureLabels{ words: words }
	context := l.context_button(data, options)!
	if options.loading {
		return context + figure_button('cache', l.t('cacheName')!, '', '', '') +
			figure_button('cost', l.t('costName')!, '', '', '')
	}
	last := data.last or { FigureUsage{} }
	spent := data.spent or { FigureUsage{} }
	rate := if value := last.cache_rate() { json2.Any(value) } else { json2.Any(json2.null) }
	cache := figure_button('cache', l.t('cacheFigureName', rate)!, '', l.t('cacheFigure', rate)!, l.cache(last, spent)!)
	cost := figure_button('cost', l.t('costFigureName', spent.cost.total)!, '', html.escape(words.cost_figure(spent.cost.total)!), l.cost(data, spent)!)
	return context + cache + cost
}

pub fn figure_styles() string {
	return $embed_file('@VMODROOT/hashish/internal/roomtranscript/figures.css').to_string()
}
