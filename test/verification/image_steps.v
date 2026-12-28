module contracts

fn image_header_step(width int, height int, got_width int, got_height int, bytes int) bool
	ensures
		!result || (width == got_width && height == got_height)
		!result || (bytes > 0 && bytes <= 67108864)
		!result || (width >= 1 && width <= 16384 && height >= 1 && height <= 16384)
{
	pixels := image_pixels(width, height)
	if pixels == 0 { return false }
	return image_buffer(pixels, width == got_width, height == got_height, bytes)
}

fn image_wire_step(raw int, limit int, decoded bool, orientation int) bool
	ensures
		!result || (decoded && orientation == 1 && raw > 0 && raw <= 20971520)
		!result || 4 * raw <= limit * 3
{
	return image_original(decoded, true, orientation, true, image_base64(raw), limit)
}

fn image_corrupt_step(raw int, limit int) bool
	ensures
		!result
{
	return image_original(false, true, 1, true, image_base64(raw), limit)
}

fn image_reflection_step(index int, extent int, orientation int, horizontal bool) int
	ensures
		result == -1 || result == index
		(index < 0 || index >= extent || extent > 16384) == (result == -1)
{
	reverse := image_reflect(orientation, horizontal)
	first := image_coordinate(index, extent, reverse)
	return image_coordinate(first, extent, reverse)
}

fn image_rotate_right_step(row int, height int) int
	ensures
		result == -1 || (result + row == height - 1 && result >= 0 && result < height)
{
	return image_coordinate(row, height, image_reflect(6, true))
}

fn image_retry_step(original int, limit int, rounded int) int
	ensures
		result == 0 || (result >= 1 && result <= original && result <= limit)
		result <= 1 || result < original
		result <= 1 || result < limit
{
	return image_smaller(image_edge(original, limit, rounded))
}

fn image_last_step(jpeg bool) bool
	ensures
		result
{
	return image_candidate(4, jpeg) >= 0 && image_candidate(5, jpeg) == -1
		&& image_smaller(1) == 1
}

fn image_nested_step(images int) bool
	ensures
		!result
{
	return image_tool(true, images)
}
