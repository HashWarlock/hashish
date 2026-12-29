module roomenv

import json2

struct StartupExample {
	shell string
	home string
	env map[string]string
	kind string
	picked map[string]string
	files []string
	folders []string
}

struct TraceSample {
	raw string
	files []string
}

struct WindowsExample {
	user string
	system string
	names []string
	env map[string]string
	values map[string]string
}

struct ShellExamples {
	revision string
	launches []StartupExample
	traces []TraceSample
	windows []WindowsExample
}

fn test_only_nonsecret_approved_shell_settings_are_projected() ! {
	data := json2.decode[ShellExamples]($embed_file('@VMODROOT/hashish/internal/roomenv/testdata/pi-shell-settings.json').to_string(),strict:true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.windows.len == 16 && data.launches.len == 16 && data.traces.len == 4
	for item in data.launches {
		plan := shell_plan(item.shell,item.home,item.env)!
		assert plan.kind == item.kind && plan.picked == item.picked
		assert plan.files == item.files && plan.folders == item.folders
	}
	for row in data.traces { assert shell_sources(row.raw)! == row.files }
	for win in data.windows {
		snap := ShellSnapshot{win.user,win.system,true,true,win.env,['Theme','Root','Leaf','Miss']}
		assert shell_values(win.names,snap)! == win.values
		if _ := shell_values(['other'],snap) { assert false }
		if _ := shell_values(win.names,ShellSnapshot{...snap,user_known:false}) { assert false }
		if _ := shell_values(win.names,ShellSnapshot{...snap,system_known:false}) { assert false }
	}
}

fn test_no_fallback_on_unavailable_or_invalid_user_setting() ! {
	snapshot := ShellSnapshot{
		allowed:['COLOR']
		user:'    COLOR    REG_EXPAND_SZ    %UNRELATED%'
		system:'    COLOR    REG_SZ    ignored'
		user_known:true
		system_known:true
		fallback:{'UNRELATED':'private'}
	}
	assert shell_values(['COLOR'],snapshot)! == {'COLOR':'%UNRELATED%'}
	if _ := shell_values(['COLOR'],ShellSnapshot{...snapshot,user:'    COLOR    REG_BINARY    unknown'}) { assert false }
	if _ := shell_plan('/bin/zsh','/demo',{'ZDOTDIR':'/proc/self'}) { assert false }
	assert shell_sources('+/tmp/../dev/fd/2:1> <sourcetrace>')!.len == 0
}
