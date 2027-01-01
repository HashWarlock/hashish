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
	file     LocalIdentity
	data     []u8
	mtime_ms i64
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
	return local_read(root, parts, maximum, false, none, 0)!
}

// The original prefix API permits truncation at capacity.
pub fn read_under(root string, parts []string, capacity int) !string {
	return local_read(root, parts, capacity, false, none, 0)!.data.bytestr()
}

// Read exactly the handle's observed size. As for read_under, the caller
// supplies a trusted root and validated, single-component names.
pub fn snapshot_under(root string, parts []string, maximum int, expected ?LocalIdentity) !LocalSnapshot {
	if maximum < 0 || parts.len == 0 { return error('Unavailable file') }
	return local_read(root, parts, maximum, true, expected, 0)!
}

// Bounded random access on the same selection. Never skip to the range by
// reading a prefix, including for offsets larger than a 32-bit file size.
pub fn range_under(root string, parts []string, expected LocalIdentity, offset i64, length int) ![]u8 {
	if parts.len == 0 || offset < 0 || length < 1 || length > 262144 || expected.inode == 0
		|| offset > expected.size || length > expected.size - offset {
		return error('Unavailable file')
	}
	snapshot := local_read(root, parts, length, false, expected, offset)!
	if snapshot.data.len != length { return error('Unavailable file') }
	return snapshot.data
}

fn (id LocalIdentity) check_window(expected ?LocalIdentity, offset i64, length int) ! {
	if before := expected {
		if id != before || offset < 0 || offset > id.size || length > id.size - offset {
			return error('Unavailable file')
		}
	} else if offset != 0 {
		return error('Unavailable file')
	}
}
