module nativeprocess

import encoding.utf8
import strings

const failed = 'Worker launch failed'

// For CRT argv entries, count every run of backslashes and
// double those before a quote (including the closing quote) and escape any
// embedded quote. CreateProcessW receives the executable separately.
fn room_command(executable string, args []string) !string {
	mut command := strings.new_builder(256)
	command.write_string('"' + executable + '"')
	// cmd.exe interprets its switches directly from the command line.
	// Quoting /c as a CRT argument prevents recognition and can leave
	// the shell reading its closed input. Only the exact /d /c prefix
	// gets special handling. Never append the command payload verbatim.
	cmd := executable.replace('\\', '/').all_after_last('/').to_lower_ascii() == 'cmd.exe'
	switches := cmd && args.len == 3 && args[0] == '/d' && args[1] == '/c'
	for i, arg in args {
		if switches && i < 2 {
			command.write_string(' ' + arg)
			continue
		}
		if arg.contains_u8(0) || !utf8.validate_str(arg) { return error(failed) }
		command.write_string(' "')
		mut slashes := 0
		for ch in arg {
			if ch == `\\` {
				slashes++
				continue
			}
			count := if ch == `"` { slashes * 2 + 1 } else { slashes }
			for _ in 0 .. count { command.write_u8(`\\`) }
			slashes = 0
			command.write_u8(ch)
		}
		for _ in 0 .. slashes * 2 { command.write_u8(`\\`) }
		command.write_u8(`"`)
	}
	return command.str()
}
