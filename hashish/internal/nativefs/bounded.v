module nativefs

// Identity and byte count come from the same open regular file. A
// selection can be supplied on a later open to reject a different file
// before reading any of its contents.
pub struct LocalIdentity {
pub:
	device u64
	inode  u64
	size   i64
}

pub struct LocalSnapshot {
pub:
	file LocalIdentity
	data []u8
}

fn (id LocalIdentity) checked_size(maximum int, expected ?LocalIdentity) !int {
	if id.inode == 0 || id.size < 0 || id.size > maximum {
		return error('Unavailable file')
	}
	if before := expected {
		if before != id { return error('Unavailable file') }
	}
	return int(id.size)
}

// A short prefix and the complete length, both from one checked handle.
pub fn prefix_under(root string, parts []string, maximum int) !LocalSnapshot {
	if maximum < 0 || parts.len == 0 { return error('Unavailable file') }
	return local_read(root, parts, maximum, false, none)!
}

// The original prefix API permits truncation at capacity.
pub fn read_under(root string, parts []string, capacity int) !string {
	return local_read(root, parts, capacity, false, none)!.data.bytestr()
}

// Read exactly the handle's observed size. As for read_under, the caller
// supplies a trusted root and validated, single-component names.
pub fn snapshot_under(root string, parts []string, maximum int, expected ?LocalIdentity) !LocalSnapshot {
	if maximum < 0 || parts.len == 0 { return error('Unavailable file') }
	return local_read(root, parts, maximum, true, expected)!
}
