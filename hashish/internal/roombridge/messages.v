module roombridge

// apps/roam/plugins/host-bridge/spec/schemas.ts, MIT, docs/vroom/PI-LICENSE.
// Reading a message and acting on a route are separate decisions.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.schema
import json2
import net.urllib

const unavailable = 'Vroom bridge unavailable'
const page_kinds = ['hello', 'ready', 'appearance', 'bye', 'pointer', 'route', 'signedOut', 'drag',
	'download']
const host_kinds = ['hello', 'values', 'pointer', 'navigate', 'download', 'over', 'drop']

struct Reading {
	status string
	kind   string
	seq    i64
	msg    map[string]json2.Any
}

fn exact(m map[string]json2.Any, keys []string) bool {
	return m.len == keys.len && keys.all(it in m)
}

fn number(v json2.Any) i64 {
	n, code := schema.schema_integer(v)
	if code != 0 || n < -9007199254740991 || n > 9007199254740991 { return -9007199254740992 }
	return n
}

fn text(v json2.Any, low int, high int) bool {
	if v !is string { return false }
	n := v.runes().len
	return n >= low && n <= high
}

fn length(v json2.Any) bool {
	return match v {
		int, i8, i16, i32, i64, u8, u16, u32, u64, f32, f64 { v.f64() >= 0 && v.f64() <= 100000 }
		else { false }
	}
}

fn geometry(v json2.Any, size bool, nullable bool) bool {
	if v is json2.Null { return nullable }
	if v !is map[string]json2.Any { return false }
	keys := if size { ['x', 'y', 'width', 'height'] } else { ['x', 'y'] }
	return exact(v, keys) && keys.all(length(field(v, it)))
}

fn values(v json2.Any) bool {
	if v !is map[string]json2.Any { return false }
	if !v.keys().all(it in ['insets', 'titlebarArea', 'titlebarAreaInsetRight', 'regions', 'linkBase'])
		|| !geometry(field(v, 'titlebarArea'), true, false)
		|| ('titlebarAreaInsetRight' in v && !length(field(v, 'titlebarAreaInsetRight')))
		|| ('linkBase' in v && !text(field(v, 'linkBase'), 1, 2048)) {
		return false
	}
	insets := field(v, 'insets')
	if insets !is map[string]json2.Any { return false }
	sides := ['top', 'bottom', 'left', 'right']
	if !exact(insets, sides) || !sides.all(length(field(insets, it))) { return false }
	regions := field(v, 'regions')
	if regions !is []json2.Any { return false }
	return valid_regions(regions)
}

fn valid_regions(regions []json2.Any) bool {
	if regions.len > 16 { return false }
	mut ids := []string{}
	for r in regions {
		if r !is map[string]json2.Any { return false }
		id := str_field(r, 'id')
		if r.len != 5 || id in ids || !text(field(r, 'id'), 1, 64)
			|| !['x', 'y', 'width', 'height'].all(length(field(r, it))) {
			return false
		}
		ids << id
	}
	return true
}

fn drag(v json2.Any) bool {
	if v !is []json2.Any { return false }
	return valid_files(v)
}

fn valid_files(v []json2.Any) bool {
	if v.len < 1 || v.len > 100 { return false }
	for item in v {
		if item !is map[string]json2.Any { return false }
		name := str_field(item, 'name')
		if item.len != 2 || !text(field(item, 'file'), 1, 64) || !text(field(item, 'name'), 1, 255)
			|| name in ['.', '..'] || name.contains('/') || name.contains('\x00') {
			return false
		}
	}
	return true
}

fn valid_caps(caps []json2.Any) bool { return caps.len <= 16 && caps.all(text(it, 1, 64)) }

fn appearance(value string) bool {
	return value in ['light', 'dark', 'system']
}

fn shape(m map[string]json2.Any, kind string, page bool, seq i64) bool {
	ask := number(field(m, 'ask')) > 0
	if kind in ['route', 'navigate'] {
		if !text(field(m, 'key'), 1, 2048) || str_field(m, 'entry') !in ['push', 'replace'] {
			return false
		}
		if page { return m.len == 5 && text(field(m, 'title'), 0, 256) }
		return m.len == 4
	}
	if page {
		return match kind {
			'hello' { m.len == 3 && appearance(str_field(m, 'appearance')) }
			'appearance' { m.len == 3 && appearance(str_field(m, 'preference')) }
			'bye' { m.len == 2 }
			'ready', 'signedOut' { m.len == 3 && seq > 0 }
			'pointer' {
				m.len == 5 && ask && seq > 0 && 'control' in m && geometry(field(m, 'control'), true, true)
			}
			'download' {
				m.len == 4 && ask && 'url' in m && (field(m, 'url') is json2.Null || text(field(m, 'url'), 1, 8192))
			}
			'drag' { m.len == 3 && drag(field(m, 'files')) }
			else { false }
		}
	}
	return match kind {
		'hello' {
			caps := field(m, 'capabilities')
			m.len == 5 && seq > 0 && caps is []json2.Any && valid_caps(caps)
				&& values(field(m, 'values'))
		}
		'values' { m.len == 4 && seq > 0 && values(field(m, 'values')) }
		'pointer' { m.len == 4 && ask && 'at' in m && geometry(field(m, 'at'), false, true) }
		'over', 'drop' {
			m.len == 3 && 'at' in m && geometry(field(m, 'at'), false, kind == 'over')
		}
		'download' { m.len == 4 && ask && text(field(m, 'file'), 1, 64) }
		else { false }
	}
}

fn read(v json2.Any, page bool) Reading {
	if v !is map[string]json2.Any { return Reading{ status: 'ignore' } }
	kind := str_field(v, 'kind')
	version := number(field(v, 'version'))
	seq := number(field(v, 'sequence'))
	known := if page { kind in page_kinds } else { kind in host_kinds }
	status := contracts.bridge_read(version == 1, page && kind == 'hello', version >= -9007199254740991, known,
		version == 1 && known && shape(v, kind, page, seq))
	if status != 2 { return Reading{ status: ['ignore', 'report', 'take', 'foreign'][status] } }
	return Reading{ status: 'take', kind: kind, seq: seq, msg: v }
}

// The frame metadata is supplied by the browser, never read out of JSON.
fn envelope(raw string, page bool, active bool, live bool, origin bool, source bool) Reading {
	if !contracts.bridge_accept(active, live, origin, source, true, raw.len) {
		return Reading{ status: 'ignore' }
	}
	v := decode(raw) or { return Reading{ status: 'report' } }
	if v !is map[string]json2.Any || !exact(v, ['channel', 'message']) || str_field(v, 'channel') != 'pi-host' {
		return Reading{ status: 'ignore' }
	}
	return read(field(v, 'message'), page)
}

pub fn route_key(key string) bool {
	if key.len > 8192 || !utf8.validate_str(key) { return false }
	mut ok := true
	for part in key.all_before('?').split('/') {
		decoded := urllib.path_unescape(part) or { return false }
		if !utf8.validate_str(decoded) || decoded in ['.', '..'] || decoded.contains('\\') {
			ok = false
			break
		}
	}
	bad := key.bytes().any(it < 32 || it == 127 || it == `\\` || it == `#`)
	return contracts.bridge_path(key.runes().len, key.starts_with('/'), key.starts_with('//'), bad, ok)
}

fn restorable(key string) bool {
	if !route_key(key) { return false }
	path := urllib.path_unescape(key.all_before('?')) or { return false }
	return !path.starts_with('/_pi-roam/') && !path.starts_with('/_p4/') && !path.starts_with('//')
		&& !path.bytes().any(it < 32 || it == 127) && !path.split('/').any(it in ['.', '..'])
}

// A link base is optional. Reject one pointing outside the pinned
// origin or containing a query, credentials, fragment or path traversal.
fn same_base(metrics json2.Any, origin string) bool {
	if metrics !is map[string]json2.Any { return false }
	if 'linkBase' !in metrics { return true }
	return valid_link_base(str_field(metrics, 'linkBase'), origin)
}

pub fn valid_link_base(link string, origin string) bool {
	if !valid_origin(origin) || link.len > 2048 { return false }
	if link == origin { return true }
	if !link.starts_with(origin + '/') || link.contains('?') { return false }
	path := link[origin.len..]
	if !route_key(path) || path.contains(' ') { return false }
	for part in path.split('/') {
		decoded := urllib.path_unescape(part) or { return false }
		if decoded.contains('/') || decoded.bytes().any(it < 32 || it == 127) { return false }
	}
	return true
}
