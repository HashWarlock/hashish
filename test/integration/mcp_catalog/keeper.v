module main

// Test-owned snapshots in the private product fixture. Only the two
// original loopback registrations can ever be selected by either layer.
import hashish
import os

fn kept_input(path string) hashish.VroomMcpKeptInput {
	if !os.exists(path) { return hashish.VroomMcpKeptInput{absent: true} }
	text := os.read_file(path) or { return hashish.VroomMcpKeptInput{unreadable: true} }
	return hashish.VroomMcpKeptInput{text: text}
}

fn kept_probe(s hashish.VroomMcpServerSettings, expected string) ! {
	life := os.read_file('owner') or {
		if os.exists('owner') { return error('Owner') }
		''
	}
	generation := route_version()
	files := hashish.vroom_mcp_kept_files(generation, kept_input('mcp.json'), kept_input('admin.json'))!
	report := s.follow_kept(files, life, true) or {
		if expected == 'denied' { return }
		return error('Apply')
	}
	if report.kind != expected { return error('Unexpected result') }
	if report.kind == 'created' {
		if life != '' || report.life == '' || s.selection()!.life != report.life { return error('New life') }
		os.write_file('owner', report.life)!
	} else if report.kind == 'removed' {
		if report.life != '' { return error('Old life') }
		os.write_file('owner', '')!
		if _ := s.selection() { return error('Not retired') }
	} else if report.life != life {
		return error('Replacement')
	}
}
