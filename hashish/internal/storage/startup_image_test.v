module storage

import json2
import os
import rand

struct ImageChecks {
	revision string
	images   []ImageExample
}

struct ImageExample {
	record  string
	value   string
	changed bool
}

fn test_pinned_startup_image_replacement_removal_and_restore() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/storage/testdata/pi-base-changes.json').to_string()
	checks := json2.decode[ImageChecks](raw, strict: true)!
	assert checks.images.len == 8
	root := os.join_path(os.temp_dir(), 'vroom-base-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'hashish.bin')
	assert StartupImage{path, ''}.changed()
	mut startup := StartupImage{}
	mut record := ''
	for sample in checks.images {
		if record != sample.record {
			record = sample.record
			os.write_file(path, record)!
			startup = StartupImage{path, fingerprint(path)}
			assert startup.hash.len == 64
		}
		if sample.value == '' { os.rm(path)! } else { os.write_file(path, sample.value)! }
		assert startup.changed() == sample.changed
	}
	assert StartupImage{path, ''}.changed()
}
