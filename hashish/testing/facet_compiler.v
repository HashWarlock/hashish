module testing

// Only the opt-in test SDK compiles V. Source is trusted native code:
// the private working copy and filtered environment are not a sandbox.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.nativeprocess
import hashish.internal.roomplugins
import json2
import os
import time

pub struct FacetTool {
pub:
	name        string
	version     int = 1
	replay_safe bool
	sequential  bool
	accept      fn (json2.Any) bool @[required]
}

pub struct FacetBuild {
pub:
	input    FacetInput
	tools    []FacetTool
	commands []string
	sections bool
	exports  []string
}

// A grant is an exclusive Unix deadline. Only the host supplies this
// callback. A member or command cannot extend the parent launch grant.
pub struct FacetAccess {
pub:
	input     FacetInput
	operation string
	members   []string
	image     string
	session   string
	member    string
	actor     Actor
}

pub type FacetPermit = fn (FacetAccess) i64

struct BuildRequest {
	input   FacetInput
	members []string
	tools   []FacetTool
	prompt  bool
	permit  FacetPermit @[required]
}

fn reviewed_build(build FacetBuild, permit FacetPermit) !BuildRequest {
	input := build.input
	if !input.enabled || !input.name.starts_with('ext.') || !model.plan_id(input.name[4..]) {
		return error(unavailable)
	}
	web := input.kind == 'web'
	if web || build.exports.len > 0 {
		if !contracts.fixture_web_plan(web, build.exports.len, build.tools.len, build.commands.len,
			build.sections) {
			return error(unavailable)
		}
	} else if !contracts.fixture_compile_methods(input.kind == 'worker', input.kind == 'server',
		build.tools.len, build.commands.len, build.sections) {
		return error(unavailable)
	}
	mut members := if web { build.exports.clone() } else { build.commands.clone() }
	for tool in build.tools {
		if tool.version < 1 || !tool.replay_safe { return error(unavailable) }
		members << tool.name
	}
	if build.sections { members << 'sections' }
	mut seen := map[string]bool{}
	for name in members {
		if !model.plan_id(name) || name in seen
			|| (web && (name in ['memory', 'main'] || name.contains('-'))) {
			return error(unavailable)
		}
		seen[name] = true
	}
	return BuildRequest{input, members, build.tools.clone(), build.sections, permit}
}

fn (r BuildRequest) deadline(operation string, image string, session string, member string, actor Actor) i64 {
	return r.permit(FacetAccess{r.input, operation, r.members.clone(), image, session, member, actor})
}

// Compiled and linked fixtures use the same discovery, caching and apply
// code. No process runs until a caller actually requests a reviewed facet.
pub fn compiled_facets(root string, path string, layout FacetLayout, builds []FacetBuild,
	permit FacetPermit, options FacetOptions) !FacetLoader {
	if root == '' || builds.len !in 1 .. 65 {
		return error(unavailable)
	}
	base := os.abs_path(root)
	opts := options.snapshot()!
	mut links := []LinkedFacet{}
	for build in builds {
		request := reviewed_build(build, permit)!
		links << LinkedFacet{
			input: request.input
			build: fn [base, path, layout, opts, request] () !Plugin {
				scan := scan_checkout(base, path, layout, opts)!
				return request.compile(base, path, layout, scan)!
			}
		}
	}
	return facet_loader(base, path, layout, links, opts)!
}

fn (r BuildRequest) compile(root string, path string, layout FacetLayout,
	scan roomplugins.NativeCheckout) !Plugin {
	began := time.now().unix()
	approved := r.deadline('compile', '', '', '', Actor{})
	if approved <= began { return error(unavailable) }
	id := nativefs.environment_directory(root) or { return error(unavailable) }
	files := scan.build_inputs(root, roomplugins.NativeFacet(r.input))!
	tree := make_tree()!
	mut removed := false
	defer { if !removed { tree.remove() or {} } }
	code, bytes := r.build_private(tree, path, layout, files, began, approved)!
	tree.remove()!
	removed = true
	current := r.deadline('compile', '', '', '', Actor{})
	granted := contracts.plugin_publish(began, time.now().unix(), approved, current, false)
	if !contracts.fixture_compile_result(code, bytes.len, granted, files.len > 0, removed) {
		return error(unavailable)
	}
	if (nativefs.environment_directory(root) or { return error(unavailable) }) != id {
		return error(unavailable)
	}
	return r.bind_image(bytes, BuildOrigin{root, id, path, layout})!
}

fn put_source(file string, data string) ! {
	os.mkdir_all(os.dir(file), mode: 0o700)!
	written, closed := nativefs.write_new(file, data)!
	if !contracts.write_complete(data.len, written, closed) { return error(unavailable) }
}

fn (r BuildRequest) build_private(tree Tree, path string, layout FacetLayout, files map[string]string,
	began i64, approved i64) !(int, []u8) {
	dir := tree.dirs.root
	checkout := os.join_path(dir, 'checkout')
	folder := if layout == .standalone { path } else { path + '/' + r.input.folder }
	entry := folder + '/' + r.input.kind + '.v'
	if entry !in files || dir.contains_any('|\n\r') { return error(unavailable) }
	for file, body in files {
		put_source(os.join_path(checkout, file), body)!
	}
	web := r.input.kind == 'web'
	if !web {
		// The SDK is the version linked into the test host. No package fetch,
		// environment-supplied V flags or lookup in the user's module cache.
		sdk := $if prod {
			$embed_file('@VMODROOT/sdk/worker/worker.v').to_string()
		} $else {
			nativefs.snapshot_under(@VMODROOT, ['sdk', 'worker', 'worker.v'], 65536, none)!.data.bytestr()
		}
		if model.sha(sdk) != 'sha256:56668b632f5a8534e5e80ff981e2418a4aaefc6066844b0ff1bfd96f4fd71a1e' {
			return error(unavailable)
		}
		put_source(os.join_path(dir, 'sdk', 'worker', 'worker.v'), sdk)!
	}
	native_name := $if windows { 'facet.exe' } $else { 'facet' }
	name := if web { 'facet.wasm' } else { native_name }
	cc := $if macos { 'clang' } $else { 'gcc' }
	compiler := @VEXE
	if !os.is_abs_path(compiler) || !os.is_executable(compiler) { return error(unavailable) }
	search := $if windows {
		os.dir(os.find_abs_path_of_executable('gcc')!) + ';' + os.join_path(os.getenv('SystemRoot'), 'System32')
	} $else {
		'/usr/bin:/bin'
	}
	mut env := {
		'PATH':        search
		'LC_ALL':      'C'
		'HOME':        tree.dirs.home
		'USERPROFILE': tree.dirs.home
		'VMODULES':    tree.dirs.home
		'TMPDIR':      tree.dirs.cache
		'TMP':         tree.dirs.cache
		'TEMP':        tree.dirs.cache
	}
	if web {
		// V delegates Wasm to its full compiler. Reuse the test host's
		// compiler tools only. Do not share HOME, VMODULES or VFLAGS.
		// An explicit per-build VMODULES directory also changes V's
		// tool-cache key. Its default is already under the private HOME.
		env.delete('VMODULES')
		tools := os.getenv('VTOOLS_CACHE_DIR')
		if tools != '' {
			if !os.is_abs_path(tools) { return error(unavailable) }
			env['VTOOLS_CACHE_DIR'] = tools
		} else {
			xdg := os.getenv('XDG_CACHE_HOME')
			cache := if xdg == '' { os.join_path(os.home_dir(), '.cache') } else { xdg }
			if !os.is_abs_path(cache) { return error(unavailable) }
			env['XDG_CACHE_HOME'] = cache
		}
	}
	base := if layout == .standalone || r.input.repository == path.all_after_last('/') {
		path
	} else {
		path + '/' + r.input.repository
	}
	modules := ['@vlib', dir, checkout, os.join_path(checkout, base), os.join_path(checkout, folder)].join('|')
	// Ordinary V development builds reread $embed_file paths at runtime.
	// Carry their bytes in the image before removing the private checkout.
	mut args := if web { ['-prod', '-b', 'wasm'] } else { ['-cc', cc, '-prod', '-no-prod-options'] }
	args << ['-path', modules, '-o', os.join_path(dir, name), os.join_path(checkout, entry)]
	if !tree.intact() || !contracts.plugin_publish(began, time.now().unix(), approved,
		r.deadline('compile', '', '', '', Actor{}), false) {
		return error(unavailable)
	}
	mut proc := nativeprocess.launch_environment(compiler, args, env, dir)!
	defer { proc.close() }
	timer := time.new_stopwatch()
	mut next := i64(100)
	mut count := 0
	for {
		active, out, diagnostics := proc.poll()!
		count += out.len + diagnostics.len
		elapsed := timer.elapsed().milliseconds()
		mut live := time.now().unix() < approved
		if elapsed >= next {
			live = contracts.plugin_publish(began, time.now().unix(), approved,
				r.deadline('compile', '', '', '', Actor{}), false)
			next = elapsed + 100
		}
		if !contracts.fixture_compile_poll(elapsed, count, live) { return error(unavailable) }
		if !active { break }
		if out.len + diagnostics.len == 0 { time.sleep(2 * time.millisecond) }
	}
	status := proc.finish()
	if status != 0 || !tree.intact() { return status, []u8{} }
	limit := if web { 1048576 } else { 16777216 }
	result := nativefs.snapshot_under(dir, [name], limit, none)!
	return status, result.data
}
