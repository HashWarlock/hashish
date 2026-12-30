module roomboard

import compress.zlib
import crypto.sha256
import encoding.binary
import hash.crc32
import hashish.internal.dashboard
import hashish.internal.model { field, parse_json, str_field }
import json2
import math
import os

fn reference_rect(data json2.Any) dashboard.BoardRect {
	r := data.as_map()
	return dashboard.BoardRect{field(r, 'x').f64(), field(r, 'y').f64(), field(r, 'w').f64(), field(r, 'h').f64(), 0}
}

fn image_fixture() !map[string]json2.Any {
	input := $embed_file('@VMODROOT/hashish/internal/roomboard/testdata/pi-board-picture.json').to_string()
	d := parse_json(input)!.as_map()
	assert str_field(d, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(d, 'cases').as_array().len == 8
	return d
}

fn test_raster_rounds_products_before_adding() {
	// Math.round(background * (1 - a) + ink * a) can round up instead
	// if either product is contracted into the addition.
	assert blend_channel(56, 31, 0.02) == 55
	assert blend_channel(1, 31, 0.15) == 5
	assert math.f64_bits(pixel_distance(2, 5)) == math.f64_bits(5.385164807134505)
	assert pixel_distance(0, 0) == 0
}

fn test_pi_raster_frames_and_every_pixel() ! {
	fixture := image_fixture()!
	for f in field(fixture, 'frames').as_array() {
		got := picture_scale(reference_rect(field(f.as_map(), 'region')))!
		assert got == field(f.as_map(), 'scale').f64()
	}
	for entry in field(fixture, 'regions').as_array() {
		expected := reference_rect(field(entry.as_map(), 'r'))
		got := region(field(entry.as_map(), 'items').as_array())!
		assert math.abs(expected.x - got.x) < 1e-8 && math.abs(expected.y - got.y) < 1e-8
		assert math.abs(expected.w - got.w) < 1e-8 && math.abs(expected.h - got.h) < 1e-8
	}
	images := field(fixture, 'images').as_array()
	assert images.len == 9
	mut count := 0
	for i, entry in images {
		record := entry.as_map()
		f := field(record, 'frame').as_map()
		items := field(record, 'items').as_array().repeat(field(record, 'repeat').int())
		frame := reference_rect(field(f, 'region'))
		pic := render(items, frame, field(f, 'scale').f64())!
		assert pic.width == field(record, 'width').int() && pic.height == field(record, 'height').int()
		assert pic.left == field(record, 'left').int(), i.str()
		assert pic.pixels.len == pic.width * pic.height * 3
		count += pic.width * pic.height
		hash := sha256.sum(pic.pixels).hex()
		expected := str_field(record, 'rgb')
		assert hash == expected, 'picture ${i}'
		if i == images.len - 1 {
			default_picture := picture(items)!
			assert sha256.sum(default_picture.pixels).hex() == expected
			if out := os.getenv_opt('HASHISH_BOARD_PNG') {
				os.write_file_array(out, pic.png()!)!
			}
		}
	}
	assert count == 5752540
}

fn test_pi_png_header_chunks_and_inflated_rows() ! {
	entries := field(image_fixture()!, 'pngs').as_array()
	assert entries.len == 1
	p := entries[0].as_map()
	pic := Picture{field(p, 'width').int(), field(p, 'height').int(), field(p, 'pixels').as_array().map(u8(it.int())), 0}
	out := pic.png()!
	assert out[..33] == field(p, 'header').as_array().map(u8(it.int()))
	mut at := 8
	for name in ['IHDR', 'IDAT', 'IEND'] {
		n := int(binary.big_endian_u32_at(out, at))
		assert out[at + 4..at + 8] == name.bytes()
		assert crc32.sum(out[at + 4..at + 8 + n]) == binary.big_endian_u32_at(out, at + 8 + n)
		if name == 'IDAT' {
			unpacked := zlib.decompress(out[at + 8..at + 8 + n])!
			assert unpacked == field(p, 'rows').as_array().map(u8(it.int()))
		}
		at += 12 + n
	}
	assert at == out.len
}

fn test_reject_unbounded_images_and_unsafe_dimensions() {
	for bad in [Picture{1601, 1, [], 0}, Picture{1, 1, [u8(1), 2], 0}, Picture{0, 0, [], 0}] {
		if _ := bad.png() {
			assert false
		}
	}
	for bad in [0.0, -1.0, 2.1, math.inf(1), math.nan()] {
		if _ := render([], dashboard.BoardRect{0, 0, 800, 800, 0}, bad) {
			assert false
		}
	}
	if _ := render([], dashboard.BoardRect{0, 0, 5000, 5000, 0}, 1) {
		assert false
	}
	if _ := render([], dashboard.BoardRect{0, 0, 2e6 + 1, 0, 0}, 0.0001) {
		assert false
	}
}
