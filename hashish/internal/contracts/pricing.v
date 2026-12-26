module contracts

// Keep pricing counts exact when interchanging samples with Pi.
pub fn price_count(tokens i64) bool
	ensures
		result == (tokens >= 0 && tokens <= 9007199254740991)
{
	return tokens >= 0 && tokens <= 9007199254740991
}

pub fn price_context(input i64, read i64, write i64) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result >= 0) == (input >= 0 && read >= 0 && write >= 0
			&& input <= 9007199254740991 && read <= 9007199254740991 && write <= 9007199254740991
			&& input + read + write <= 9007199254740991)
		result < 0 || result == input + read + write
{
	if !price_count(input) || !price_count(read) || !price_count(write) { return -1 }
	tokens := input + read + write
	if !price_count(tokens) { return -1 }
	return tokens
}

// Start at -1. Equal thresholds keep the first match, even in unsorted tables.
pub fn price_select(tokens i64, current i64, candidate i64) bool
	ensures
		result == (candidate > current && candidate < tokens)
{
	return current < candidate && tokens > candidate
}

pub fn price_short_writes(writes i64, long_writes i64) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result >= 0) == (long_writes >= 0 && long_writes <= writes && writes <= 9007199254740991)
		result < 0 || (result <= writes && result + long_writes == writes)
{
	if !price_count(writes) || long_writes < 0 || long_writes > writes { return -1 }
	return writes - long_writes
}

// Without a provider split, an image model prices all output as images.
pub fn price_images(output i64, enabled bool, split bool, images i64) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result >= 0) == (output >= 0 && output <= 9007199254740991
			&& (!split || (images >= 0 && images <= 9007199254740991)))
		result < 0 || result <= output
		result < 0 || enabled || result == 0
		result < 0 || !enabled || (split && images < output) || result == output
		result < 0 || !enabled || !split || images >= output || result == images
{
	if !price_count(output) || (split && !price_count(images)) { return -1 }
	if !enabled { return 0 }
	if split && images < output { return images }
	return output
}
