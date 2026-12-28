module contracts

// The host owns model limits. Check these before reading any attachments.
pub fn image_limits(width int, height int, bytes int) bool
	ensures
		result == (width > 0 && width <= 16384 && height > 0 && height <= 16384
			&& bytes > 0 && bytes <= 27962028)
{
	return width > 0 && width <= 16384 && height > 0 && height <= 16384
		&& bytes > 0 && bytes <= 27962028
}

// Consult the header before decoding. Recheck the decoded buffer before use.
pub fn image_pixels(width int, height int) int
	ensures
		result == 0 || (result > 0 && result <= 16777216)
		result == 0 || (width > 0 && width <= 16384 && height > 0 && height <= 16384)
		result == 0 || result == width * height
		width <= 0 || height <= 0 || width > 16384 || height > 16384
			|| width * height > 16777216 || result > 0
{
	if width <= 0 || width > 16384 || height <= 0 || height > 16384 { return 0 }
	pixels := width * height
	if pixels > 16777216 { return 0 }
	return pixels
}

pub fn image_buffer(pixels int, same_width bool, same_height bool, bytes int) bool
	ensures
		result == (pixels > 0 && pixels <= 16777216 && same_width && same_height
			&& bytes == pixels * 4)
		!result || (bytes > 0 && bytes <= 67108864)
{
	return pixels > 0 && pixels <= 16777216 && same_width && same_height && bytes == pixels * 4
}

// Exact padded wire size. Refuse empty payloads and sources beyond 20 MiB.
pub fn image_base64(raw int) int
	ensures
		(result == -1) == (raw < 1 || raw > 20971520)
		result == -1 || (result >= 4 && result <= 27962028)
		result == -1 || (result * 3 >= 4 * raw && (result - 4) * 3 < 4 * raw)
		result == -1 || result == 4 * ((raw + 2) / 3)
{
	if raw < 1 || raw > 20971520 { return -1 }
	return 4 * ((raw + 2) / 3)
}

pub fn image_original(decoded bool, inline_type bool, orientation int, within bool, wire int,
	limit int) bool
	ensures
		result == (decoded && inline_type && orientation == 1 && within
			&& wire >= 4 && wire <= limit && limit <= 27962028)
		decoded || !result
		orientation == 1 || !result
{
	return decoded && inline_type && orientation == 1 && within && wire >= 4 && wire <= limit
		&& limit <= 27962028
}

// Map the source axis to one upright coordinate after any transpose.
pub fn image_coordinate(index int, extent int, reverse bool) int
	ensures
		(result == -1) == (index < 0 || index >= extent || extent > 16384)
		result == -1 || (result >= 0 && result < extent)
		result == -1 || !reverse || result + index == extent - 1
		result == -1 || reverse || result == index
{
	if index < 0 || index >= extent || extent > 16384 { return -1 }
	if reverse { return extent - 1 - index }
	return index
}

// Orientation 5 through 8 swaps axes before reflection.
pub fn image_reflect(orientation int, horizontal bool) bool
	ensures
		!horizontal || result == (orientation == 2 || orientation == 3 || orientation == 6
			|| orientation == 7)
		horizontal || result == (orientation == 3 || orientation == 4 || orientation == 7
			|| orientation == 8)
{
	if horizontal {
		return orientation == 2 || orientation == 3 || orientation == 6 || orientation == 7
	}
	return orientation == 3 || orientation == 4 || orientation == 7 || orientation == 8
}

// Bound the result of floating point aspect-ratio rounding.
pub fn image_edge(original int, limit int, rounded int) int
	ensures
		(result == 0) == (original <= 0 || original > 16384 || limit <= 0 || limit > 16384)
		result == 0 || (result >= 1 && result <= original && result <= limit)
		result == 0 || rounded > 0 || result == 1
		result == 0 || rounded <= 0 || rounded > original || rounded > limit || result == rounded
		result == 0 || rounded <= result || result == original || result == limit
{
	if original <= 0 || original > 16384 || limit <= 0 || limit > 16384 { return 0 }
	if rounded < 1 { return 1 }
	if original <= limit && rounded > original { return original }
	if rounded > limit { return limit }
	return rounded
}

// PNG is 0, JPEG is its quality. -1 ends the pass.
pub fn image_candidate(index int, jpeg bool) int
	ensures
		(result == -1) == (index < 0 || index > 4)
		(result == 0) == ((jpeg && index == 4) || (!jpeg && index == 0))
		(result == 80) == ((jpeg && index == 0) || (!jpeg && index == 1))
		(result == 70) == ((jpeg && index == 1) || (!jpeg && index == 2))
		(result == 55) == ((jpeg && index == 2) || (!jpeg && index == 3))
		(result == 40) == ((jpeg && index == 3) || (!jpeg && index == 4))
{
	if index < 0 || index > 4 { return -1 }
	mut slot := index
	if !jpeg { slot = index - 1 }
	if slot == 0 { return 80 }
	if slot == 1 { return 70 }
	if slot == 2 { return 55 }
	if slot == 3 { return 40 }
	return 0
}

pub fn image_smaller(edge int) int
	ensures
		(result == 0) == (edge <= 0 || edge > 16384)
		result == 0 || (result >= 1 && result <= edge)
		edge <= 1 || result < edge
		edge <= 1 || edge > 16384 || (4 * result <= 3 * edge && 3 * edge < 4 * result + 4)
{
	if edge <= 0 || edge > 16384 { return 0 }
	if edge == 1 { return 1 }
	return 3 * edge / 4
}

pub fn image_tool(nested bool, images int) bool
	ensures
		result == (!nested && images > 0)
{
	return !nested && images > 0
}
