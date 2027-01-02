module roomtranscript

import hashish.internal.model { FigureCost, FigureUsage, TranscriptFigures }
import json2

fn figure_abort() !string {
	panic('Uncommitted or unauthorized draw')
}

fn figure_visible() !string {
	return 'new'
}

fn test_figure_watch_commits_gaps_and_authority() {
	mut view := FigureWatch{}
	assert view.update(true, true, 0, figure_visible).markup == 'new'
	for _ in 0 .. 200 {
		assert !view.update(true, true, 0, figure_abort).changed
	}
	assert view.update(true, true, 1, figure_visible).changed
	assert !view.update(true, false, 0, figure_abort).changed
	loading := view.update(true, false, 2, figure_abort)
	assert loading.changed && loading.markup == ''
	assert !view.update(true, false, 3, figure_abort).changed
	assert !view.update(true, true, 2, figure_abort).changed
	failure := view.update(true, true, 3, fn () !string { return error('hidden frame') })
	assert failure.failed && failure.changed && failure.markup == ''
	assert view.update(true, true, 3, figure_visible).markup == 'new'
	assert view.update(false, true, 0, figure_abort).changed
	assert !view.update(true, true, 4, figure_abort).changed
	mut bad := FigureWatch{}
	assert bad.update(true, true, -1, figure_abort).changed
	assert !bad.update(true, true, 0, figure_abort).changed
}

struct FigureTestWords {}

fn (w FigureTestWords) text(key string, args []json2.Any) !string {
	return key + '"<svg>' + args.map(it.str()).join(',')
}

fn (w FigureTestWords) cost_figure(amount f64) !string {
	return '<cost>' + amount.str()
}

fn test_figure_markup_escapes_catalog_and_limits_what_is_disclosed() ! {
	usage := FigureUsage{ input: 5, cache_read: 3, cache_write: 2, cost: FigureCost{ total: 1.23 } }
	words := FigureTestWords{}
	for i, tokens in [799, 800, 949, 950, 1000, 2000] {
		data := TranscriptFigures{ context: i64(tokens), last: usage, spent: usage }
		text := figure_bar(data, FigureOptions{ capacity: 1000 }, words)!
		level := ['neutral', 'warning', 'warning', 'negative', 'negative', 'negative'][i]
		assert text.contains('data-semantic="' + level + '"')
		assert !text.contains('<svg>') && !text.contains('<cost>') && text.contains('&lt;cost&gt;')
		assert text.count('<button ') == 3 && text.count('<template>') == 3
		assert text.contains('cacheFigureName') && text.contains('0.3')
		assert text.contains('1.23')
		if tokens >= 1000 {
			assert text.contains('value="1.0"')
		}
	}
	unknown := figure_bar(TranscriptFigures{}, FigureOptions{}, words)!
	assert unknown.contains('contextUnknownName') && unknown.contains('noFigure')
	data := TranscriptFigures{ context: 12345, last: usage, spent: usage }
	loading := figure_bar(data, FigureOptions{ loading: true }, words)!
	assert loading.count('data-figure-loading') == 3
	assert !loading.contains('12345') && !loading.contains('1.23') && !loading.contains('<template>')
	pending := figure_bar(data, FigureOptions{ window_pending: true }, words)!
	assert !pending.contains('12345') && pending.contains('1.23')
	assert pending.count('data-figure-loading') == 1
	if _ := figure_bar(data, FigureOptions{ capacity: 0 }, words) {
		assert false
	}
}
