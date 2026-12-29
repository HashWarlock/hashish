module testing

import encoding.hex
import hashish.internal.model
import json2

pub fn (w PageWorld) record_frames() ! {
	if w.page.browser.call('record_frames', '', '')! != '' { return error(page_unavailable) }
}

// Observe synthetic link traffic only. The adapter reports the bytes
// in order and this side projects them with the same decoder as a
// RecordedLink. Reject the entire snapshot on overflow or private data.
pub fn (w PageWorld) sent_frames() ![]SentFrame {
	text := w.page.browser.call('sent_frames', '', '')!
	value := model.parse_json(text) or { return error(page_unavailable) }
	if value !is []json2.Any || value.as_array().len > 256 { return error(page_unavailable) }
	mut s := w.page.server.instance
	s.gate.lock()
	tokens := s.issued.keys()
	s.gate.unlock()
	mut result := []SentFrame{}
	for item in value.as_array() {
		if item !is string || item.str().len % 2 != 0 { return error(page_unavailable) }
		data := hex.decode(item.str()) or { return error(page_unavailable) }
		if !public_text(data.bytestr(), tokens) { return error(page_unavailable) }
		result << frame_of(data)
	}
	return result
}

pub fn (w PageWorld) holds() ![]SentFrame {
	return w.sent_frames()!.filter(it.kind == 'hold')
}
