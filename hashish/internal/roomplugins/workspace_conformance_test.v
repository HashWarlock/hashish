module roomplugins

import json2
import os
import rand

struct ChordWorkspaceCases {
	revision    string
	paths       []string
	memberships []ChordMembership
	installs    []ChordInstall
	hashes      []ChordPackageHash
	packages    []ChordPackageCase
}

struct ChordMembership {
	globs   []string
	members []string
}

struct ChordInstall {
	dir        string
	workspaces map[string][]string
	top        string
}

struct ChordPackageHash {
	own      string
	above    string
	expected string
}

struct ChordPackageCase {
	source   string
	boundary string
	files    map[string]string
	refused  bool
	expected PackageProvenance
}

// Each list shares a budget across all paths, as a single repository
// would. The fixture is generated from the pinned Chord functions, with
// both supported workspace shapes normalized to directory -> pattern list.
fn test_pinned_chord_workspace_resolution() ! {
	input := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-workspaces.json').to_string()
	cases := json2.decode[ChordWorkspaceCases](input, strict: true)!
	catalog := bundled()!
	assert cases.revision == catalog.revision
	assert cases.paths.len == 10 && cases.memberships.len == 24
	assert cases.installs.len == 14 && cases.hashes.len == 8
	for i, row in cases.memberships {
		mut budget := ListingBudget{}
		for path in cases.paths {
			member := budget.workspace_member(path, row.globs)!
			assert member == (path in row.members), 'workspaceMember ${i}: ${path}'
		}
	}
	for i, row in cases.installs {
		mut budget := ListingBudget{}
		top := budget.install_top(row.dir, row.workspaces)!
		assert top == row.top, 'installTop ${i}: ${row.dir}'
	}
	for i, row in cases.hashes {
		assert package_hash(row.own, row.above) == row.expected, 'packageHash ${i}'
	}
	assert cases.packages.len == 20
	root := os.join_path(os.temp_dir(), 'hashish-workspaces-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or { panic(err) } }
	for i, row in cases.packages {
		check_chord_package(os.join_path(root, i.str()), row, i)!
	}
}

// Only the source and its ancestors contain synthetic manifests. A
// separate directory and fresh reader isolate each scan and its cache.
fn check_chord_package(root string, row ChordPackageCase, i int) ! {
	assert workspace_path(row.source)
	assert row.source == 'repo' || row.source.starts_with('repo/')
	os.mkdir_all(os.join_path(root, row.source))!
	for dir, text in row.files {
		assert workspace_path(dir)
		assert dir == row.source || row.source.starts_with(dir + '/')
		os.write_file(os.join_path(root, dir, 'package.json'), text)!
	}
	mut reader := FolderReader{
		root:  root
		path:  'repo'
		layer: 'own'
	}
	actual := reader.package_of(row.source, row.boundary) or {
		assert row.refused && err.msg() == folder_listing_error, 'packageOf ${i}: ${err}'
		return
	}
	assert !row.refused, 'packageOf ${i} should be refused'
	assert actual == row.expected, 'packageOf ${i}'
}
