module roomterminal

// An opt-in, single-render terminal surface. Only bounded, filtered write
// frames are collected. The child cannot ask this host to act on its behalf.
import crypto.rand
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import json2
import os
import time

const isolated_error = 'Terminal plugin unavailable'
const child_bridge = $embed_file('@VMODROOT/hashish/internal/roomterminal/bootstrap.cjs').to_string()

pub struct PluginScope {
pub:
	principal     string
	product       string
	room          string
	bundle_digest string
}

pub struct PluginGrant {
pub:
	member     bool
	active     bool
	approved   bool
	generation i64
	expires_ms i64
}

pub struct PluginDisplay {
pub:
	code   int
	writes []string
}

fn sandbox_version(input string) bool {
	parts := input.split('.')
	if parts.len != 3 || parts.any(it.len !in 1 .. 7 || !it.bytes().all(it.is_digit())) {
		return false
	}
	return contracts.sandbox_runtime(parts[0].int(), parts[1].int(), parts[2].int())
}

fn runtime_ok(node string, dir string) !bool {
	if !os.is_abs_path(node) || !os.is_file(node) || node.contains_u8(0)
		|| os.file_name(node).to_lower_ascii() !in ['node', 'node.exe'] {
		return false
	}
	mut p := nativeprocess.launch_environment(node, ['--version'], map[string]string{}, dir)!
	defer { p.close() }
	mut version := ''
	timer := time.new_stopwatch()
	for timer.elapsed() < 5 * time.second {
		alive, out, err_text := p.poll()!
		if version.len + out.len > 48 || err_text != '' { return false }
		version += out
		if !alive {
			return p.finish() == 0 && version.starts_with('v') && sandbox_version(version[1..].trim_space())
		}
		time.sleep(time.millisecond)
	}
	return false
}

fn (g PluginGrant) current(first PluginGrant, issued i64) bool {
	return contracts.facet_grant(g.member, g.active, g.approved, issued, time.now().unix_milli(),
		first.generation, g.generation, first.expires_ms, g.expires_ms)
}

pub fn run_isolated(scope PluginScope, node string, source string, approve fn (PluginScope) PluginGrant) !PluginDisplay {
	return isolated_display(scope, node, source, approve) or { return error(isolated_error) }
}

fn isolated_display(scope PluginScope, node string, source string, approve fn (PluginScope) PluginGrant) !PluginDisplay {
	if !model.valid_principal(scope.principal) || !roomfs.valid_product(scope.product)
		|| !roomfs.valid_room(scope.room) || source.len !in 1 .. 8388609 || scope.bundle_digest != model.sha(source) {
		return error(isolated_error)
	}
	issued := time.now().unix_milli()
	first := approve(scope)
	if !first.current(first, issued) { return error(isolated_error) }
	temp := os.join_path(os.real_path(os.temp_dir()), 'vroom-terminal-' + rand.bytes(16)!.hex())
	os.mkdir(temp, mode: 0o700)!
	defer { os.rmdir_all(temp) or {} }
	dir := os.real_path(temp)
	trusted := runtime_ok(node, dir)!
	admitted := contracts.sandbox_admit(approve(scope).current(first, issued), scope.bundle_digest == model.sha(source),
		trusted, source.len)
	if !admitted { return error(isolated_error) }
	script := os.join_path(dir, 'bootstrap.cjs')
	os.write_file(script, child_bridge)!
	frame := chord.start_frame(json2.Any({
		'base':     json2.Any('vroom')
		'combined': ''
		'columns':  80
		'rows':     24
		'colors':   'truecolor'
		'mode':     'dark'
		'locales':  [json2.Any('en')]
	}), source)!
	mut p := nativeprocess.launch_terminal_isolate(node, dir)!
	defer { p.close() }
	mut reader := chord.FrameReader{}
	mut writes := []string{}
	mut offset := 0
	mut bytes := 0
	mut diagnostics := 0
	mut count := 0
	mut status := -1
	mut script_present := true
	clock := time.new_stopwatch()
	mut checked := i64(-100)
	for contracts.sandbox_limit(clock.elapsed().milliseconds(), bytes, diagnostics, count) {
		elapsed := clock.elapsed().milliseconds()
		if elapsed - checked >= 100 {
			if !approve(scope).current(first, issued) { return error(isolated_error) }
			checked = elapsed
		}
		if offset < frame.len {
			// Single-frame bootstrap. The trusted reader consumes the full
			// source before evaluating it. No writes go to running plugins.
			size := if frame.len - offset == 513 {
				511
			} else {
				int_min(512, frame.len - offset)
			}
			if p.send_frame(frame[offset..offset + size].bytestr()) {
				offset += size
				continue
			}
		}
		alive, chunk, errors := p.poll()!
		bytes += chunk.len
		diagnostics += errors
		if !contracts.sandbox_limit(clock.elapsed().milliseconds(), bytes, diagnostics, count) {
			break
		}
		if chunk.len == 0 {
			if !alive { break }
			time.sleep(time.millisecond)
			continue
		}
		if script_present {
			os.rm(script)!
			script_present = false
		}
		for msg in reader.push(chunk.bytes())! {
			count++
			live := contracts.sandbox_limit(clock.elapsed().milliseconds(), bytes, diagnostics, count)
			match contracts.sandbox_message_action(live, status >= 0, msg.kind == 'write', msg.kind == 'exit', msg.code) {
				1 { writes << chord.filter_output(msg.data)! }
				2 { status = int(msg.code) }
				else { return error(isolated_error) }
			}
		}
		if status >= 0 {
			reader.finish()!
			g := approve(scope)
			if !contracts.sandbox_publish(admitted, g.generation == first.generation, g.current(first, issued),
				status >= 0, offset == frame.len && contracts.sandbox_limit(clock.elapsed().milliseconds(), bytes, diagnostics, count)) {
				break
			}
			return PluginDisplay{status, writes}
		}
	}
	return error(isolated_error)
}
