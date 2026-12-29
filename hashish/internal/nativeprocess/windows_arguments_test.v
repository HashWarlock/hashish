module nativeprocess

// Check the wire representation on every OS. The connector test also
// executes the command on the Windows runner with an isolated environment.
fn test_windows_command_switches_and_literal_arguments() ! {
	cmd := r'C:\Windows\System32\cmd.exe'
	approved := ['/d', '/c', 'echo pi']
	assert room_command(cmd, approved)! == r'"C:\Windows\System32\cmd.exe" /d /c "echo pi"'
	assert room_command('D:/Test OS/CMD.EXE', approved)! == '"D:/Test OS/CMD.EXE" /d /c "echo pi"'
	assert room_command('worker.exe', approved)! == '"worker.exe" "/d" "/c" "echo pi"'
	assert room_command('othercmd.exe', approved)! == '"othercmd.exe" "/d" "/c" "echo pi"'
	assert room_command(cmd, ['/c', 'echo pi'])! == r'"C:\Windows\System32\cmd.exe" "/c" "echo pi"'
	assert room_command(cmd, ['/d', '/c', 'a', 'b'])!.ends_with(' "/d" "/c" "a" "b"')
	assert room_command('worker.exe', ['', r'a b\', 'a"b', '東京'])! == r'"worker.exe" "" "a b\\" "a\"b" "東京"'
	for bad in ['echo\x00pi', u8(255).ascii_str()] {
		if _ := room_command(cmd, ['/d', '/c', bad]) {
			assert false
		}
	}
}
