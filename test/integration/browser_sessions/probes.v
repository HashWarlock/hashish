module main

import hashish.testing
import json2
import os

// Translation for the pinned browser callbacks only. Selector mapping,
// navigation and wheel bounds stay in V. No script or cookie enters V.
struct ProbeRequest {
	op     string
	handle int
	target string
	value  string
	view   testing.Viewport
	x      int
	y      int
	dx     int
	dy     int
}

struct ProbeResponse {
	complete bool = true
	handle   int
	text     string
	errors   []string
	missing  bool
}

fn probe_request() !ProbeRequest {
	line := os.get_raw_line()
	if line.len !in 1 .. 8193 { return error('Invalid browser command') }
	return json2.decode[ProbeRequest](line)!
}

fn probe_target(selector string) !string {
	return match selector {
		'#field' { '#field' }
		'[data-probe-input]' { '#input' }
		'[data-probe-echo]' { '#echo' }
		'[data-probe-push]' { '#next' }
		'[data-probe-error]' { '#error' }
		else { return error('Unknown probe target') }
	}
}

fn run_probes() ! {
	pages := testing.browser_pages(dispatch)
	defer { pages.finish() or {} }
	for {
		request := probe_request()!
		if request.op == 'end' {
			pages.finish()!
			return
		}
		if request.op == 'start' {
			id := pages.start(request.view)!
			println(json2.encode(ProbeResponse{handle:id}))
			continue
		}
		current := pages.page(request.handle)!
		page := current.browser
		mut text := ''
		mut missing := false
		match request.op {
			'size' { page.size(request.view.width, request.view.height, request.view.phone)! }
			'open' { page.open(request.target)! }
			'click' {
				page.click(probe_target(request.target)!)!
				if request.target == '[data-probe-error]' { page.ready('#reported')! }
			}
			'text' { text = page.text(probe_target(request.target)!)! }
			'type' { page.type_text(probe_target(request.target)!, request.value)! }
			'history' { text = json2.encode(page.history()!) }
			'wheel' { page.wheel(request.x, request.y, request.dx, request.dy)! }
			'forward', 'back', 'reload' {
				page.navigate(request.op) or {
					if err.msg() != 'no history entry' { return err }
					missing = true
				}
			}
			'screenshot' { page.screenshot()! }
			'close' { pages.close(request.handle)! }
			else { return error('Unknown probe operation') }
		}
		println(json2.encode(ProbeResponse{ handle: request.handle, text: text, errors: current.errors.errors(), missing: missing }))
	}
}
