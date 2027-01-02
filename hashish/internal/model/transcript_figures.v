module model

// Only numbers cross from Durable's approved snapshot to the reader.
// No provider, bucket, message, file reference or hidden expansion is kept.
import hashish.internal.contracts

pub struct FigureCost {
pub:
	input       f64
	output      f64
	cache_read  f64
	cache_write f64
	total       f64
}

pub struct FigureUsage {
pub:
	input        i64
	output       i64
	cache_read   i64
	cache_write  i64
	total_tokens i64
	cost         FigureCost
}

pub fn (u FigureUsage) prompt() !i64 {
	total := contracts.figure_sum(contracts.figure_sum(u.input, u.cache_read), u.cache_write)
	if total < 0 { return error('Invalid prompt size') }
	return total
}

pub fn (u FigureUsage) cache_rate() ?f64 {
	total := u.prompt() or { return none }
	if total == 0 { return none }
	return f64(u.cache_read) / f64(total)
}

pub struct TranscriptFigures {
pub:
	context ?i64
	last    ?FigureUsage
	spent   ?FigureUsage
}
