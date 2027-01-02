module nativefs

// One serial owner per notification. A signal never carries file data.
// Platforms that report no entry name request one comparison of the
// authorized paths. The caller owns every handle and closes it explicitly.
@[noinit]
pub struct Notification {
pub:
	identity LocalIdentity
	file     bool
mut:
	fd       int = -1
	vnode    int = -1
	handle   voidptr
	closed   bool
	registry bool
	parent   bool
	key      voidptr
}

pub struct NativeChange {
pub:
	gone    bool
	unknown bool
	names   []string
}

const notify_error = 'Watch unavailable'

// The root is trusted. Each component has already passed the machine's
// path policy. A missing path and a denied path are distinct outcomes.
pub fn notify_under(root string, parts []string, file bool) !&Notification {
	placement_names(parts)!
	if file && parts.len == 0 { return error(notify_error) }
	$if windows {
		if file { return error(notify_error) }
		return notify_windows(root, parts)!
	} $else $if linux || macos {
		return notify_posix(root, parts, file)!
	} $else {
		return error(notify_error)
	}
}

pub fn (mut n Notification) close() {
	if n.closed { return }
	n.closed = true
	$if windows {
		n.close_windows()
	} $else $if linux || macos {
		n.close_posix()
	}
}

pub fn (mut n Notification) take() !NativeChange {
	if n.closed { return error(notify_error) }
	$if linux {
		return n.take_linux()!
	} $else $if macos {
		return n.take_darwin()!
	} $else $if windows {
		return n.take_windows()!
	} $else {
		return error(notify_error)
	}
}

// A bounded wait shares the host's event loop. Never create background
// threads or timers that outlive an owner's cancellation.
pub fn wait_notifications(sources []&Notification, ms int) !bool {
	if sources.len < 1 || sources.len > 64 || ms < 0 || ms > 1000
		|| sources.any(it.closed) { return error(notify_error) }
	$if windows {
		return wait_windows(sources, ms)!
	} $else $if linux || macos {
		return wait_posix(sources, ms)!
	} $else {
		return error(notify_error)
	}
}

// Only two fixed environment keys. Never accept arbitrary registry
// locations from a room, addon or command.
pub fn notify_registry(user bool) !&Notification {
	$if windows { return notify_windows_key(user)! }
	return error(notify_error)
}
