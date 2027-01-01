module nativefs

import os

// Only the staging inode is writable. A producer can neither choose a
// destination nor rename files. All handles live for one callback.
@[noinit]
pub struct UploadSink {
	file JournalFile
}

pub fn (sink UploadSink) append(chunk []u8) ! {
	if chunk.len !in 1 .. 262145 { return error(upload_failed) }
	sink.file.append(chunk.bytestr())!
}

pub fn (sink UploadSink) flush() ! {
	sink.file.sync()!
}

pub struct Landing {
pub:
	renamed  bool
	finished bool
}

// Nonnegative means the producer flushed this many bytes and approved
// publication. A negative result abandons the stage, including empty files.
pub fn land_under(root string, names []string, stage string, expected ?LocalIdentity,
	produce fn (UploadSink) i64) !Landing {
	placement_names(names)!
	if !os.is_abs_path(root) || root.contains('\x00') || names.len == 0
		|| !recovery_child(stage) || !stage.starts_with('.vroom-upload-')
		|| stage.to_lower() == names.last().to_lower() {
		return error(upload_failed)
	}
	return land_local(root, names, stage, expected, produce)!
}
