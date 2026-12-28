module storage

import crypto.sha256
import hashish.internal.contracts
import hashish.internal.nativefs
import os

// Vroom ships its base and embedded browser assets in one native image.
// Pin the location at launch. After an atomic install os.executable() can
// refer to the old deleted image. Compare the new bytes at the old path.
pub struct StartupImage {
	path string
	hash string
}

fn fingerprint(path string) string {
	if !os.is_abs_path(path) { return '' }
	image := nativefs.snapshot_under(os.dir(path), [os.base(path)], 64 * 1024 * 1024, none) or {
		return ''
	}
	return sha256.sum(image.data).hex()
}

pub fn startup_image() StartupImage {
	path := os.executable()
	return StartupImage{path, fingerprint(path)}
}

pub fn (base StartupImage) changed() bool {
	now := fingerprint(base.path)
	return contracts.apply_base(base.hash != '', now != '', now == base.hash)
}
