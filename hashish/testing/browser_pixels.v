module testing

// Compare caller-owned synthetic screenshots in memory. Browser cookies,
// file paths, pixel data and screenshot contents never enter diagnostics.
import hashish.internal.contracts
import hashish.internal.nativefs
import hashish.internal.roomimages

@[noinit]
pub struct BrowserImage {
	width  int
	height int
	rgba   []u8 @[skip]
}

pub fn (_ BrowserImage) str() string { return '[private browser image]' }

// Keep paths out of the driver protocol. The host supplies its own
// private root and gives the adapter numbered, exclusive capture names.
pub fn browser_capture(root string, index int, view Viewport) !BrowserImage {
	if index < 0 || index >= 4096 { return error(page_unavailable) }
	png := nativefs.snapshot_under(root, ['capture-' + index.str() + '.png'], 20971520, none) or {
		return error(page_unavailable)
	}
	return browser_image(png.data, view)!
}

pub struct PixelRegion {
pub:
	x      int
	y      int
	width  int
	height int
}

@[params]
pub struct PixelOptions {
pub:
	region    ?PixelRegion
	tolerance int
	limit     int
}

pub struct PixelDifference {
pub:
	matches     bool
	pixels      int
	changed     int
	max_delta   int
	first_x     int = -1
	first_y     int = -1
}

pub fn browser_image(data []u8, view Viewport) !BrowserImage {
	if !contracts.browser_start(true, view.width, view.height, true) { return error(page_unavailable) }
	rgba := roomimages.screenshot_pixels(data, view.width, view.height) or {
		return error(page_unavailable)
	}
	return BrowserImage{view.width, view.height, rgba}
}

// Compare all four channels. Each pixel contributes at most one change.
// The first mismatch uses absolute coordinates even in a cropped region.
pub fn (before BrowserImage) compare(after BrowserImage, options PixelOptions) !PixelDifference {
	area := options.region or { PixelRegion{0, 0, before.width, before.height} }
	if before.width != after.width || before.height != after.height
		|| !contracts.browser_region(before.width, before.height, area.x, area.y, area.width, area.height) {
		return error(page_unavailable)
	}
	expected := before.width * before.height * 4
	if before.rgba.len != expected || after.rgba.len != expected {
		return error(page_unavailable)
	}
	total := area.width * area.height
	if contracts.browser_difference(total, options.limit, 0, options.tolerance) < 0 {
		return error(page_unavailable)
	}
	mut changed := 0
	mut peak := 0
	mut x0 := -1
	mut y0 := -1
	for y in area.y .. area.y + area.height {
		for x in area.x .. area.x + area.width {
			offset := (y * before.width + x) * 4
			mut delta := 0
			for i in offset .. offset + 4 {
				d := contracts.browser_channel(before.rgba[i], after.rgba[i])
				if d > delta { delta = d }
			}
			if delta > peak { peak = delta }
			if delta <= options.tolerance { continue }
			if changed == 0 {
				x0 = x
				y0 = y
			}
			changed++
		}
	}
	return PixelDifference{
		matches: contracts.browser_difference(total, options.limit, changed, options.tolerance) == 1
		pixels: total
		changed: changed
		max_delta: peak
		first_x: x0
		first_y: y0
	}
}
