module roomfiles

import hashish.internal.contracts

// A mention carries a display name on any OS. The trailing slash belongs
// to the label. Folder mentions carry text only, even for Windows paths.
pub fn (p MachinePath) drag_name(label string) string {
	if label.ends_with('/') || p.names.len == 0 { return '' }
	return p.names.last()
}

// Keep the issuing scope in the trusted host. A drag does not create a
// ticket or touch the directory until the receiver requests the bytes.
@[noinit]
pub struct FileDrag {
	hold FileHold
	path string
pub:
	name string
}

pub fn (h FileHold) drag(path string, label string) !FileDrag {
	parts(path)!
	name := machine_path(path)!.drag_name(label)
	if name == '' { return error(unavailable) }
	return FileDrag{h, path, name}
}

pub fn (d FileDrag) str() string {
	return d.name
}

// Resolve this relative target against the issuing host's own origin.
// Never pass a sign-in identifier or a caller-selected origin to the drop.
pub fn (d FileDrag) download() !string {
	h := d.hold
	selected := h.select_path(d.path, 'download')!
	if selected.at.kind != 'file' { return error(unavailable) }
	grant := selected.access.lease.grant
	if grant.generation != h.grant.generation
		|| !contracts.transfer_reach(h.grant.use_machine, grant.use_machine,
		h.grant.folders == grant.folders) {
		return error(unavailable)
	}
	return h.server.issue(selected.access, 'download', 'once')!
}
