module storage

import hashish.internal.contracts
import hashish.internal.model { jsonl_store_name }
import hashish.internal.nativefs
import os
import time

// A writer owns this directory until close. Readers only hold the short
// publication guard while taking a bounded snapshot.
@[noinit]
pub struct JournalDirectory {
	root   string
	name   string
	writer bool
	guard  nativefs.Journal
}

pub fn open_journal_directory(root string, name string, writer bool, create bool) !JournalDirectory {
	if root == '' || root.contains('\x00') || name.len !in 1 .. 129 || !name[0].is_alnum()
		|| !name.bytes().all(it.is_alnum() || it in [45, 46, 95]) || !windows_component(name)
		|| (create && !writer) {
		return error(invalid_store)
	}
	base := os.abs_path(root)
	local(base, name) or { return error(invalid_store) }
	if create {
		publish_jsonl_store(base, name, {
			'main.jsonl': ''
		})!
	}
	guard := nativefs.open_journal(base, name, writer) or { return error(invalid_store) }
	return JournalDirectory{base, name, writer, guard}
}

pub fn (dir &JournalDirectory) close() {
	dir.guard.close()
}

pub fn (dir &JournalDirectory) leave() {
	dir.guard.leave()
}

pub fn (dir &JournalDirectory) enter() ! {
	dir.acquire(fn (_ string, _ string) ! {})!
}

fn (dir &JournalDirectory) acquire(observe fn (string, string) !) ! {
	for attempt in 1 .. 6 {
		if dir.guard.enter() {
			if dir.guard.current() { return }
			dir.guard.leave()
			return error(invalid_store)
		}
		if !contracts.journal_retry(attempt, true, false) { break }
		observe('retry', '')!
		time.sleep(time.Duration(5 * attempt * attempt) * time.millisecond)
	}
	return error('Durable journal is busy')
}

pub fn (dir &JournalDirectory) read() !map[string]string {
	if !dir.guard.current() { return error(invalid_store) }
	files := read_jsonl_store(dir.root, dir.name)!
	if !dir.guard.current() { return error(invalid_store) }
	return files
}

// A non-cooperating Pi writer can change the marker file during a scan.
// Retry only a change witnessed by this reader. Never repair on a read.
pub fn (dir &JournalDirectory) snapshot(observe fn (string, string) !) !map[string]string {
	dir.acquire(observe)!
	defer { dir.leave() }
	for attempt in 1 .. 6 {
		before := dir.marker()!
		files := dir.read() or {
			if contracts.journal_retry(attempt, false, before != dir.marker()!) { continue }
			return error(invalid_store)
		}
		if before == files['main.jsonl'] { return files }
		if !contracts.journal_retry(attempt, false, true) { break }
	}
	return error(invalid_store)
}

fn (dir &JournalDirectory) marker() !string {
	sizes := store_sizes(dir.root, dir.name)!
	return read_store_file(dir.root, dir.name, 'main.jsonl', sizes['main.jsonl'])!
}

fn original_size(files map[string]string, name string) int {
	return if name in files { files[name].len } else { -1 }
}

// A crash during replacement may leave one extra .reclaim file. Reserve
// room to read that file on the next recovery, even for a partial append.
fn check_staging_space(files map[string]string, staged int) ! {
	if staged == 0 { return }
	mut remaining := store_byte_limit - staged
	mut count := 1
	for name, data in files {
		if name.ends_with('.reclaim') { continue }
		count++
		if count > store_file_limit || data.len > remaining { return error(invalid_store) }
		remaining -= data.len
	}
}

pub fn (dir &JournalDirectory) check_append(files map[string]string, touched []string) ! {
	if !dir.writer { return error(invalid_store) }
	mut largest := 0
	for name in touched {
		if files[name].len > largest { largest = files[name].len }
	}
	check_staging_space(files, largest)!
}

// Run a single append per touched file in first-use order. Descriptors
// stay pinned between append and flush. Only state 6 releases receipts.
// The observer is internal to the storage tests and receives no content.
pub fn (dir &JournalDirectory) publish(original map[string]string, appended map[string]string,
	order []string, observe fn (string, string) !) !int {
	if !dir.writer || original.len > appended.len || appended.len > store_file_limit
		|| 'main.jsonl' !in original || 'main.jsonl' !in appended {
		return error(invalid_store)
	}
	mut seen := map[string]bool{}
	for name in order {
		if name in seen || name == 'main.jsonl' || !jsonl_store_name(name)
			|| name.ends_with('.reclaim') || name !in appended {
			return error(invalid_store)
		}
		seen[name] = true
	}
	for name, prior in original {
		if name !in appended || !appended[name].starts_with(prior) { return error(invalid_store) }
	}
	for name, data in appended {
		changed := original_size(original, name) != data.len
		if changed != (name in seen || name == 'main.jsonl') { return error(invalid_store) }
	}
	mut outputs := []nativefs.JournalFile{cap: order.len + 1}
	mut closed := 0
	defer {
		for i in closed .. outputs.len { outputs[i].close() or {} }
	}
	mut written := 0
	mut flushed := 0
	mut names := false
	mut main := false
	mut confirmed := false
	for {
		step := contracts.journal_phase(order.len, written, flushed, names, main, confirmed, false)
		match step {
			1, 4 {
				name := if step == 1 { order[written] } else { 'main.jsonl' }
				size := original_size(original, name)
				observe('append', name)!
				file := dir.guard.open_output(name, size)!
				outputs << file
				offset := if size < 0 { 0 } else { size }
				file.append(appended[name][offset..])!
				if step == 1 { written++ } else { main = true }
			}
			2, 5 {
				name := if step == 2 { order[flushed] } else { 'main.jsonl' }
				observe('flush', name)!
				outputs[closed].sync()!
				closed++
				outputs[closed - 1].close()!
				if step == 2 { flushed++ } else { confirmed = true }
			}
			3 {
				observe('directory', '')!
				dir.guard.sync_dir()!
				names = true
			}
			6 {
				if !dir.guard.current() { return error(invalid_store) }
				return step
			}
			else { return error(invalid_store) }
		}
	}
	return error(invalid_store)
}

fn replace_journal_file(guard nativefs.Journal, name string, data string, observe fn (string, string) !) ! {
	temp := name + '.reclaim'
	observe('stage', temp)!
	file := guard.open_output(temp, -1)!
	mut done := false
	defer { if !done { file.close() or {} } }
	file.append(data)!
	observe('flush', temp)!
	file.sync()!
	done = true
	file.close()!
	observe('rename', name)!
	guard.replace(name)!
}

// Recovery is planned against the complete directory before any mutation.
// Truncate only a torn marker suffix. Never rewrite an earlier marker.
// Sidecar replacement uses an exclusive synced sibling, then atomic rename.
pub fn (dir &JournalDirectory) repair(original map[string]string, retained map[string]string,
	reopening bool, observe fn (string, string) !) ! {
	main := 'main.jsonl'
	if !dir.writer || main !in original || main !in retained
		|| !original[main].starts_with(retained[main]) || (!reopening && original[main] != retained[main]) {
		return error(invalid_store)
	}
	mut largest := 0
	for name, data in retained {
		if name !in original || !jsonl_store_name(name) || name.ends_with('.reclaim')
			|| !original[name].contains(data) {
			return error(invalid_store)
		}
		if name != main && data != original[name] && data.len > largest { largest = data.len }
	}
	check_staging_space(original, largest)!
	for name, _ in original {
		if !jsonl_store_name(name) { return error(invalid_store) }
	}
	if reopening {
		file := dir.guard.open_output(main, original[main].len)!
		mut done := false
		defer { if !done { file.close() or {} } }
		if original[main] != retained[main] { file.truncate(retained[main].len)! }
		file.sync()!
		done = true
		file.close()!
	}
	for name, _ in original {
		if name.ends_with('.reclaim') { dir.guard.discard(name)! }
	}
	for name, data in original {
		if name == main || name.ends_with('.reclaim') { continue }
		if name !in retained {
			observe('remove', name)!
			dir.guard.discard(name)!
		} else if retained[name] != data {
			replace_journal_file(dir.guard, name, retained[name], observe)!
		}
	}
	dir.guard.sync_dir()!
	if dir.read()! != retained { return error(invalid_store) }
}
