module roomenv

import hashish.internal.contracts
import hashish.internal.nativefs
import json2
import os
import rand

struct NotificationRow {
	index    int
	platform string
	outcome  string
}

struct NotificationTape {
	revision string
	rows     []NotificationRow
}

fn event_label(step int) string {
	return match step {
		2 { 'gone' }
		1 { 'file' }
		-1 { 'failed' }
		else { 'none' }
	}
}

fn check_replacement(root string, replace_dir bool) !string {
	path := os.join_path(root, 'conf.d')
	os.mkdir(path)!
	mut folder := nativefs.notify_under(root, ['conf.d'], false)!
	defer { folder.close() }
	os.rmdir(path)!
	if replace_dir { os.mkdir(path)! }
	if !nativefs.wait_notifications([folder], 1000)! { return error('No removal') }
	change := folder.take()!
	if replace_dir { os.rmdir(path)! }
	return event_label(contracts.settings_event(true, true, change.gone, true, false, false, false))
}

fn check_file_signal(root string, which int) !string {
	path := os.join_path(root, 'display')
	os.write_file(path, 'gold')!
	$if macos {
		mut file := nativefs.notify_under(root, ['display'], true)!
		defer { file.close() }
		if which == 2 {
			os.write_file(os.join_path(root, 'temporary'), 'blue')!
			replace(os.join_path(root, 'temporary'), path)!
		} else {
			os.write_file(path, 'blue')!
		}
		if !nativefs.wait_notifications([file], 1000)! { return error('No file change') }
		ch := file.take()!
		return if ch.unknown || ch.gone { 'file' } else { 'none' }
	} $else {
		// Inject the same file change, replacement or read error into
		// the shared decision in the absence of a Darwin kernel.
		return event_label(contracts.settings_file_event(true, true, which == 1, which == 2, which == 7))
	}
}

fn test_pinned_native_notification_callbacks() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomenv/testdata/pi-settings-native.json').to_string()
	tape := json2.decode[NotificationTape](data, strict: true)!
	assert tape.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && tape.rows.len == 10
	root := os.join_path(os.temp_dir(), 'notify-play-' + rand.uuid_v4())
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	for index, row in tape.rows {
		assert index == row.index
		assert row.platform == if index in [1, 2, 7] { 'darwin' } else { 'linux' }
		mut result := ''
		match index {
			0 {
				mut folder := nativefs.notify_under(root, [], false)!
				defer { folder.close() }
				os.write_file(os.join_path(root, '.zshrc'), 'test')!
				assert nativefs.wait_notifications([folder], 1000)!
				event := folder.take()!
				$if linux {
					assert event.names.len == 1
					result = 'change/' + event.names[0]
				} $else {
					assert event.unknown
					continue
				}
			}
			1, 2, 7 { result = check_file_signal(root, index)! }
			3 {
				assert nativefs.notify_under(root, [], true) == none
				assert nativefs.notify_under(root, ['missing'], true) == none
				$if !macos { assert nativefs.notify_under(root, ['display'], true) == none }
				result = 'none'
			}
			4, 9 {
				$if windows { continue }
				result = check_replacement(root, index == 4)!
			}
			5 { result = event_label(contracts.settings_event(true, true, false, true, true, true, true)) }
			6 { result = event_label(contracts.settings_event(true, true, true, true, false, true, true)) }
			8 { result = nativefs.locate_under(root, ['absent'])!.kind }
			else { return error('unrecognized case') }
		}
		assert result == row.outcome, 'notification ${index}'
	}
}
