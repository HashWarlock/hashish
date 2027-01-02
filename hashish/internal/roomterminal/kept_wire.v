module roomterminal

// pi-env protocol v1 and terminals/kept-tag.ts (MIT, docs/vroom/PI-LICENSE).
// The trusted transport handles process setup, sync, cancellation and
// framing of the byte stream. This side accepts one complete frame at
// a time. No machine token, environment or process arguments enter a view.
import encoding.binary
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import json2
import math

const kept_unreachable = 'Terminal machine unavailable'
const kept_unsupported = 'Machine cannot retain terminals'
const kept_invalid = 'Invalid retained terminal response'

struct KeptPacket {
	kind    int
	body    map[string]json2.Any
	payload []u8
}

struct KeptTag {
	session  string
	terminal string
	number   int
	name     string
	folder   string
}

struct KeptEntry {
	id        string
	tag       KeptTag
	started   i64
	exit_code ?int
}

fn kept_encode(kind int, request i64, obj map[string]json2.Any, data []u8) ![]u8 {
	text := model.encode(json2.Any(obj))
	if data.len > 16777216 || text.len > 16777216 { return error(kept_invalid) }
	length := 9 + text.len + data.len
	if !contracts.kept_frame(length, text.len, length + 4, request, request) {
		return error(kept_invalid)
	}
	mut out := []u8{cap: length + 4}
	out << binary.big_endian_get_u32(u32(length))
	out << u8(kind)
	out << binary.big_endian_get_u32(u32(request))
	out << binary.big_endian_get_u32(u32(text.len))
	out << text.bytes()
	out << data
	return out
}

fn kept_packet(frame []u8, id i64) !KeptPacket {
	if frame.len < 15 { return error(kept_invalid) }
	claimed := i64(binary.big_endian_u32(frame))
	actual := i64(binary.big_endian_u32_at(frame, 5))
	size := i64(binary.big_endian_u32_at(frame, 9))
	if !contracts.kept_frame(claimed, size, frame.len, id, actual) { return error(kept_invalid) }
	stop := 13 + int(size)
	text := frame[13..stop].bytestr()
	if !utf8.validate_str(text) { return error(kept_invalid) }
	body := model.parse_json(text) or { return error(kept_invalid) }
	if body is map[string]json2.Any {
		return KeptPacket{int(frame[4]), body, frame[stop..].clone()}
	}
	return error(kept_invalid)
}

fn kept_int(obj map[string]json2.Any, key string, lo i64, hi i64) !i64 {
	v := model.field(obj, key)
	match v {
		int, i64, u64, f64 {
			n := v.f64()
			if n >= f64(lo) && n <= f64(hi) && n == math.floor(n) { return i64(n) }
		}
		else {}
	}
	return error(kept_invalid)
}

fn kept_tag(raw json2.Any) ?KeptTag {
	if raw !is map[string]json2.Any { return none }
	tag := raw.as_map()
	if tag.len != 4 + int('folder' in tag) { return none }
	who := model.field(tag, 'owner')
	if who !is map[string]json2.Any { return none }
	owner := who.as_map()
	room := model.str_field(owner, 'session')
	terminal := model.str_field(tag, 'terminal')
	number := kept_int(tag, 'number', 1, 2147483647) or { return none }
	name := model.field(tag, 'name')
	folder := model.str_field(tag, 'folder')
	if owner.len != 2 || model.str_field(owner, 'kind') != 'session' || room == '' || !safe_label(room, 256)
		|| !valid_terminal_id(terminal) || name !is string || !safe_label(name.str(), 512) {
		return none
	}
	if 'folder' in tag && !placed_folder(folder) { return none }
	return KeptTag{room, terminal, int(number), name.str(), folder}
}

// Tags are data from another process. Accept only an absolute placed
// folder, with no relative segments, empty names or embedded controls.
fn placed_folder(folder string) bool {
	if !valid_location('device', folder) { return false }
	posix := folder.starts_with('/')
	if !posix && folder.contains('/') { return false }
	unc := folder.starts_with(r'\\')
	parts := if posix {
		folder[1..]
	} else if unc {
		folder[2..].replace('\\', '/')
	} else {
		folder[3..].replace('\\', '/')
	}
	if parts == '' { return !unc }
	names := parts.split('/')
	if unc {
		if names.len < 3 || names[0] in ['', '?', '.', '..'] || names[1] in ['', '.', '..'] {
			return false
		}
		if names.len == 3 && names[2] == '' { return true }
	}
	return !names.any(it in ['', '.', '..'])
}

// Only the trusted open adapter writes the machine tag. No task id,
// access token, user input, command line or output is included.
pub fn (s TerminalStore) open_tag(effect TerminalEffect) !string {
	w := effect.window
	if effect.kind != 'open' || !valid_terminal_id(w.terminal) || w.number < 1
		|| !safe_label(w.name, 60) || !placed_folder(w.folder) || effect.kept != '' {
		return error(store_refused)
	}
	permit := s.ticket('open', w)!
	mut db := s.database(false, false)!
	defer { db.close() }
	found := window_find(db, s.scope.room, w.terminal)!
	if !found.pending || found.row != w || window_rows(db,
		"SELECT 1 FROM calls WHERE room=? AND id=? AND nonce=? AND operation='open' AND done=0",
		[s.scope.room, w.terminal, effect.token], 1)!.len != 1 {
		return error(store_refused)
	}
	s.finish(db, permit)!
	return model.encode(json2.Any({
		'owner':    json2.Any({
			'kind':    json2.Any('session')
			'session': json2.Any(s.scope.room)
		})
		'terminal': json2.Any(w.terminal)
		'number':   json2.Any(w.number)
		'name':     json2.Any(w.name)
		'folder':   json2.Any(w.folder)
	}))
}

fn kept_entries(body map[string]json2.Any) ![]KeptEntry {
	raw := model.field(body, 'terminals')
	if raw !is []json2.Any { return error(kept_invalid) }
	values := raw.as_array()
	if values.len > 32768 { return error(kept_invalid) }
	mut seen := map[string]bool{}
	mut entries := []KeptEntry{cap: values.len}
	for value in values {
		if value !is map[string]json2.Any { return error(kept_invalid) }
		obj := value.as_map()
		id := model.str_field(obj, 'id')
		if id == '' || !safe_label(id, 200) || id in seen { return error(kept_invalid) }
		seen[id] = true
		tag := kept_tag(model.field(obj, 'tag')) or { continue }
		time_value := model.field(obj, 'startedAt')
		match time_value {
			int, i64, u64, f64 {}
			else { return error(kept_invalid) }
		}
		n := time_value.f64()
		if !(n >= -9007199254740991.0 && n <= 9007199254740991.0) || 'exitCode' !in obj {
			return error(kept_invalid)
		}
		mut code := ?int(none)
		if model.field(obj, 'exitCode') !is json2.Null {
			code = int(kept_int(obj, 'exitCode', -2147483648, 2147483647)!)
		}
		entries << KeptEntry{id, tag, if n <= 0 { i64(0) } else { i64(n) }, code}
	}
	entries.sort_with_compare(kept_earlier)
	return entries
}

fn kept_earlier(a &KeptEntry, b &KeptEntry) int {
	if a.started < b.started { return -1 }
	if a.started > b.started { return 1 }
	return if a.id < b.id {
		-1
	} else if a.id == b.id {
		0
	} else {
		1
	}
}
