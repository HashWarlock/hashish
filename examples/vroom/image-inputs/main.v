module main

// Prepare a chart in memory. No file, credentials or model connection.
import encoding.base64
import hashish
import image
import image.png
import json2

fn main() {
	run() or {
		eprintln('Image preparation failed')
		exit(1)
	}
}

fn run() ! {
	mut chart := image.new_nrgba(image.rect(0, 0, 400, 100))
	for y in 0 .. 100 {
		for x in 0 .. 400 {
			i := 4 * (y * 400 + x)
			chart.pix[i] = 230
			chart.pix[i + 1] = 173
			chart.pix[i + 2] = 28
			chart.pix[i + 3] = if y >= 80 - (x / 100) * 20 { u8(255) } else { u8(0) }
		}
	}
	limits := hashish.VroomImageLimits{max_width: 200}
	data := base64.encode(png.encode_to_bytes(chart)!)
	start := json2.Any({'type': json2.Any('text'), 'text': 'Billing trend'})
	end := json2.Any({'type': json2.Any('text'), 'text': 'Compare the last four runs.'})
	content := [
		start,
		json2.Any({'type': json2.Any('image'), 'mimeType': 'image/png', 'data': data}),
		end,
	]
	fitted := hashish.fit_vroom_images(content, limits)!
	if fitted.content.len != 3 || fitted.notes.len != 1 { return error('Expected a fitted chart') }
	println('Billing  |  ' + fitted.notes[0])
	broken := json2.Any({'type': json2.Any('image'), 'mimeType': 'image/png', 'data': 'AAAA'})
	tool := json2.Any({'output': json2.Any([start, broken, end])})
	prepared := hashish.fit_vroom_tool_images(tool, false, limits)!.as_map()
	blocks := prepared['output']!.as_array()
	if blocks.len != 2 || prepared['diagnostics']!.as_array().len != 1 {
		return error('Expected an omission note')
	}
	println('Billing  |  Damaged chart omitted')
	for block in blocks { println('Billing  |  ' + block.as_map()['text']!.str()) }
}
