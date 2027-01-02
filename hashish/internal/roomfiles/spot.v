module roomfiles

import encoding.utf8
import net.urllib

// An address is display state, never authority. A host resolves it against
// its own workspace and reader before showing any mounted data.
pub struct FileSpot {
pub:
	conversation string
	machine      string
	path         string
}

fn conversation_key(value string) bool {
	return value.len in 1 .. 21 && value[0] != `0` && value.bytes().all(it.is_digit())
}

fn machine_key(id string) bool {
	return id.len in 1 .. 201 && id !in ['.', '..'] && !id.contains_any('/\\\x00') && utf8.validate_str(id)
}

pub fn parse_spot(segments []string, pane bool) !FileSpot {
	conversation := if pane && segments.len > 0 && conversation_key(segments[0]) {
		segments[0]
	} else {
		''
	}
	index := if conversation == '' { 0 } else { 1 }
	if index == segments.len { return FileSpot{ conversation: conversation } }
	id := segments[index]
	if !machine_key(id) { return error(unavailable) }
	return FileSpot{conversation, id, segments_path(segments[index + 1..])!}
}

pub fn (spot FileSpot) segments(pane bool) ![]string {
	mut result := []string{}
	if spot.conversation != '' {
		if !pane || !conversation_key(spot.conversation) { return error(unavailable) }
		result << spot.conversation
	}
	if spot.machine == '' && spot.path == '' { return result }
	if !machine_key(spot.machine) || (pane && result.len == 0 && conversation_key(spot.machine)) {
		return error(unavailable)
	}
	path := machine_path(spot.path)!
	names := path.segments()
	if segments_path(names)! != path.path() { return error(unavailable) }
	result << spot.machine
	result << names
	return result
}

pub fn (s FileServer) pane_link(spot FileSpot) !string {
	pieces := spot.segments(true)!
	prefix := '/w/' + s.workspace.scope.room + '/-/~side/pi.files.pane'
	if pieces.len == 0 { return prefix }
	return prefix + '/' + pieces.map(url_component(it, false).replace('%3A', ':')).join('/')
}

pub fn (s FileServer) parse_pane_link(address string) !FileSpot {
	prefix := '/w/' + s.workspace.scope.room + '/-/~side/pi.files.pane'
	if address == prefix { return FileSpot{} }
	if address.len > 13024 || !address.starts_with(prefix + '/') { return error(unavailable) }
	mut segments := []string{}
	for raw in address[prefix.len + 1..].split('/') {
		segments << urllib.path_unescape(raw)!
	}
	spot := parse_spot(segments, true)!
	if s.pane_link(spot)! != address { return error(unavailable) }
	return spot
}

// Wire addresses may refer to a Windows drive or a POSIX name with '\'
// even on a Linux relay. Parsing or formatting one never opens a path.
pub fn (s FileServer) transfer_address(route string, machine string, path string) !string {
	if route !in ['download', 'upload', 'page'] { return error(unavailable) }
	spot := FileSpot{ machine: machine, path: path }
	segments := spot.segments(false)!
	if segments.len == 0 { return error(unavailable) }
	return '/x/pi.files/' + route + '/' + s.workspace.scope.room + '/' +
		segments.map(url_component(it, false)).join('/')
}
