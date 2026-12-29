module pluginworker

import hashish.internal.extensions
import hashish.internal.nativeprocess

// Build once at host startup. Both the method list and executable bytes
// are private copies. Only the host chooses the scratch directory.
@[noinit]
pub struct Base {
	spec  Spec
	image extensions.WorkerBase
}

pub fn build(scratch string, spec Spec) !Base {
	plugin := Spec{ ...spec, members: spec.members.clone() }
	validate_spec(plugin)!
	image := extensions.build_worker_base(scratch, plugin.name, plugin.digest) or {
		return error(unavailable)
	}
	return Base{plugin, image}
}

// An embedding test host can supply a reviewed compiler result directly.
// No installed executable is substituted if capture or a lease fails.
pub fn captured(scratch string, spec Spec, bytes []u8) !Base {
	plugin := Spec{ ...spec, members: spec.members.clone() }
	validate_spec(plugin)!
	image := extensions.captured_worker_base(scratch, plugin.name, plugin.digest, bytes) or {
		return error(unavailable)
	}
	return Base{plugin, image}
}

// A fresh manifest identifies the bytes actually captured at startup.
pub fn (base Base) inputs() map[string]string {
	return base.image.inputs()
}

pub fn (base Base) start(root string, principal string, product string, room string,
	expiry fn (string, string, string, string, string, string) i64) !Worker {
	return open_worker(root, principal, product, room, base.spec, expiry, base.image)!
}

// Prevent further launches now. Existing children keep their leases
// until each is closed or fails. Only the final release removes the image.
pub fn (base Base) close() ! {
	base.image.close() or { return error(unavailable) }
}

fn launch(spec Spec, image ?extensions.WorkerBase) !&nativeprocess.RoomProcess {
	if base := image { return base.launch()! }
	return extensions.launch_pinned_worker(spec.name, spec.digest)!
}
