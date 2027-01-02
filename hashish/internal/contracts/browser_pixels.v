module contracts

// The decoded buffer is a tightly packed RGBA image. A comparison must
// name a nonempty region wholly inside the current viewport.
pub fn browser_region(width int, height int, x int, y int, w int, h int) bool
	ensures
		result == (width >= 1 && width <= 4096 && height >= 1 && height <= 4096
			&& x >= 0 && y >= 0 && w > 0 && h > 0 && x <= width - w && y <= height - h)
		!result || (x + w <= width && y + h <= height)
		!result || (x < width && y < height && w <= width && h <= height)
		!result || (w * h > 0 && w * h <= 16777216)
{
	if width < 1 || width > 4096 || height < 1 || height > 4096 { return false }
	if x < 0 || y < 0 || w <= 0 || h <= 0 { return false }
	return x <= width - w && y <= height - h
}

pub fn browser_channel(before int, after int) int
	requires
		before >= 0 && before <= 255
		after >= 0 && after <= 255
	ensures
		result >= 0 && result <= 255
		(result == 0) == (before == after)
		result == before - after || result == after - before
{
	if before > after { return before - after }
	return after - before
}

// No hidden tolerance. The default budget accepts zero differences.
pub fn browser_difference(pixels int, limit int, changed int, tolerance int) int
	ensures
		result >= -1 && result <= 1
		(result == -1) == (pixels < 1 || pixels > 16777216 || limit < 0 || limit > pixels
			|| changed < 0 || changed > pixels || tolerance < 0 || tolerance > 255)
		result != 1 || (changed >= 0 && changed <= limit && limit <= pixels)
		result != 0 || changed > limit
{
	if pixels < 1 || pixels > 16777216 || limit < 0 || limit > pixels
		|| changed < 0 || changed > pixels || tolerance < 0 || tolerance > 255 { return -1 }
	if changed > limit { return 0 }
	return 1
}
