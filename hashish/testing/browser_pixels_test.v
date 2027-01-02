module testing

import hashish.internal.contracts
import image
import image.png
import json2
import os
import rand

fn test_capture_reader_uses_numbered_private_png_files() ! {
	root := os.join_path(os.temp_dir(), 'tiles-' + rand.uuid_v4())
	os.mkdir(root, mode:0o700)!
	defer { os.rmdir_all(root) or {} }
	view := Viewport{width:320, height:240}
	bytes := png.encode_to_bytes(image.new_nrgba(image.rect(0,0,320,240)))!
	os.write_file_array(os.join_path(root, 'capture-0.png'), bytes)!
	ref := browser_image(bytes, view)!
	assert browser_capture(root, 0, view)!.compare(ref)!.matches
	for missing in [-1, 1, 4096] {
		if _ := browser_capture(root, missing, view) { assert false }
	}
	$if !windows {
		os.symlink('capture-0.png', os.join_path(root, 'capture-1.png'))!
		if _ := browser_capture(root, 1, view) { assert false }
	}
}

fn test_browser_pixels_compare_rgba_with_explicit_region_and_budget() ! {
	view := Viewport{width: 320, height: 240}
	mut img := image.new_nrgba(image.rect(0, 0, view.width, view.height))
	original := png.encode_to_bytes(img)!
	before := browser_image(original, view)!
	clear := before.compare(before)!
	assert clear.matches && clear.changed == 0 && clear.max_delta == 0
	assert clear.pixels == 76800 && clear.first_x == -1 && clear.first_y == -1
	assert before.str() == '[private browser image]'
	assert !json2.encode(before).contains('rgba')
	offset := (view.width * 3 + 4) * 4
	img.pix[offset] = 7
	img.pix[offset + 1] = 6
	img.pix[offset + 3] = 8
	img.pix[img.pix.len - 1] = 255
	after := browser_image(png.encode_to_bytes(img)!, view)!
	diff := before.compare(after)!
	assert !diff.matches && diff.changed == 2 && diff.max_delta == 255
	assert diff.first_x == 4 && diff.first_y == 3
	assert before.compare(after, limit: 2)!.matches
	assert !before.compare(after, limit: 1)!.matches
	last := after.compare(before, tolerance: 8)!
	assert last.first_x == 319 && last.first_y == 239 && last.changed == 1
	part := PixelRegion{4, 3, 1, 1}
	assert before.compare(after, region: part, tolerance: 8)!.matches
	assert !before.compare(after, region: part, tolerance: 7)!.matches
	assert before.compare(after, region: PixelRegion{5, 3, 8, 8})!.matches
	assert before.compare(after, region: PixelRegion{319, 239, 1, 1})!.max_delta == 255
}

fn test_browser_pixels_reject_invalid_buffers_sizes_and_budgets() ! {
	view := Viewport{width: 320, height: 240}
	image_a := png.encode_to_bytes(image.new_nrgba(image.rect(0, 0, 320, 240)))!
	image_b := png.encode_to_bytes(image.new_nrgba(image.rect(0, 0, 240, 320)))!
	before := browser_image(image_a, view)!
	other := browser_image(image_b, Viewport{width:240, height:320})!
	if _ := before.compare(other) { assert false }
	empty := BrowserImage{320, 240, []u8{}}
	if _ := before.compare(empty) { assert false }
	if _ := empty.compare(before) { assert false }
	for invalid in [image_b, image_a[..image_a.len - 1], 'private test content'.bytes(), []u8{}] {
		if _ := browser_image(invalid, view) { assert false } else {
			assert !err.msg().contains('private test content')
		}
	}
	for width in [-1, 0, 239, 4097, max_int] {
		if _ := browser_image(image_a, Viewport{width:width, height:240}) { assert false }
	}
	for crop in [PixelRegion{-1,0,1,1}, PixelRegion{0,-1,1,1}, PixelRegion{0,0,0,1},
		PixelRegion{319,0,2,1}, PixelRegion{0,239,1,2}, PixelRegion{max_int,0,max_int,1}] {
		if _ := before.compare(before, region:crop) { assert false }
	}
	for opts in [PixelOptions{limit:-1}, PixelOptions{tolerance:-1}, PixelOptions{tolerance:256},
		PixelOptions{region:PixelRegion{0,0,1,1},limit:2}] {
		if _ := before.compare(before, opts) { assert false }
	}
	for a in 0 .. 256 {
		for b in 0 .. 256 {
			delta := contracts.browser_channel(a,b)
			assert delta == if a > b { a - b } else { b - a }
		}
	}
}
