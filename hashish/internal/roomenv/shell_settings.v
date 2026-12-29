module roomenv

import encoding.utf8
import hashish.internal.contracts
import strings

const invalid_setting = 'Shell settings unavailable'

pub struct ShellPlan {
pub:
	kind string
	picked map[string]string
	files []string
	folders []string
}

fn settings_path(path string) bool {
	return path.len in 1 .. 4097 && path.starts_with('/') && !path.contains('\x00')
		&& !path.contains('\n') && !path.contains('\r') && !path.contains('//')
		&& path.split('/').all(it != '..' && it != '.')
		&& path !in ['/dev','/proc'] && !path.starts_with('/dev/') && !path.starts_with('/proc/')
}

// Pure POSIX startup plan. The host separately approves and opens files.
// Never execute startup scripts or inherit the agent process environment.
pub fn shell_plan(shell string, home string, env map[string]string) !ShellPlan {
	if !settings_path(home) || !settings_path(shell) || env.len > 4096 { return error(invalid_setting) }
	mut picked := map[string]string{}
	for name,value in env {
		if !contracts.settings_start(name) { continue }
		if value.len > 32768 || value.contains('\x00') { return error(invalid_setting) }
		picked[name] = value
	}
	name := shell.all_after_last('/')
	kind := if name in ['bash','zsh','fish'] { name } else if name in ['nu','nushell'] { 'nu' } else { 'other' }
	mut files := []string{}
	mut folders := []string{}
	base := home.trim_right('/')
	match kind {
		'bash' {
			for file in ['.bash_profile','.bash_login','.profile','.bashrc'] { files << base+'/'+file }
			files << ['/etc/profile','/etc/bashrc']
		}
		'zsh' {
			zdot := if picked['ZDOTDIR'] != '' { picked['ZDOTDIR'].trim_right('/') } else { base }
			for file in ['.zshenv','.zprofile','.zshrc','.zlogin'] { files << zdot+'/'+file }
			files << ['/etc/zshenv','/etc/zprofile','/etc/zshrc','/etc/zlogin']
		}
		'fish' {
			xdg := if picked['XDG_CONFIG_HOME'] != '' { picked['XDG_CONFIG_HOME'].trim_right('/') } else { base+'/.config' }
			files << [xdg+'/fish/config.fish',xdg+'/fish/fish_variables','/etc/fish/config.fish']
			folders << [xdg+'/fish/conf.d','/etc/fish/conf.d']
		}
		'nu' {}
		else { files << [base+'/.profile','/etc/profile'] }
	}
	if !files.all(settings_path(it)) || !folders.all(settings_path(it)) { return error(invalid_setting) }
	return ShellPlan{kind,picked,files,folders}
}

pub fn shell_sources(trace string) ![]string {
	if trace.len > 1048576 || !utf8.validate_str(trace) { return error(invalid_setting) }
	mut found := map[string]bool{}
	for line in trace.split('\n') {
		if !line.starts_with('+/') || !line.ends_with('> <sourcetrace>') { continue }
		parts := line[1..].all_before_last('> <sourcetrace>')
		if !parts.contains(':') { continue }
		n := parts.all_after_last(':')
		path := parts.all_before_last(':')
		if n != '' && n.bytes().all(it.is_digit()) && settings_path(path) { found[path] = true }
		if found.len > 4096 { return error(invalid_setting) }
	}
	return found.keys()
}

struct Setting {
	text string
	expand bool
}

// A trusted reader passes only nonsecret, authorized inputs, including
// names that may appear inside expansions. All lookups are one level.
pub struct ShellSnapshot {
pub:
	user string
	system string
	user_known bool
	system_known bool
	fallback map[string]string
	allowed []string
}

fn setting_name(name string) bool {
	return name.len in 1 .. 129 && name.bytes().all(it.is_alnum() || it == `_`)
}

fn registry_text(raw string, names map[string]bool) !map[string]Setting {
	if raw.len > 1048576 || raw.contains('\x00') || !utf8.validate_str(raw) { return error(invalid_setting) }
	mut result := map[string]Setting{}
	for line in raw.replace('\r\n','\n').split('\n') {
		if !line.starts_with('    ') { continue }
		fields := line[4..].split_nth('    ',3)
		if fields.len < 2 { continue }
		key := fields[0].to_upper()
		if key !in names { continue }
		if fields[1] !in ['REG_SZ','REG_EXPAND_SZ'] { return error(invalid_setting) }
		value := fields[2] or { '' }
		if value.len > 32768 { return error(invalid_setting) }
		result[key] = Setting{value,fields[1] == 'REG_EXPAND_SZ'}
	}
	return result
}

fn expand_setting(value string, all map[string]string) !string {
	mut out := strings.new_builder(value.len)
	mut i := 0
	for i < value.len {
		if value[i] != `%` { out.write_u8(value[i]); i++; continue }
		end := value.index_after('%',i+1) or { out.write_string(value[i..]); break }
		if end == i+1 { out.write_u8(`%`); i++; continue }
		ref := value[i+1..end].to_upper()
		out.write_string(all[ref] or { value[i..end+1] })
		if out.len > 32768 { return error(invalid_setting) }
		i = end+1
	}
	if out.len > 32768 { return error(invalid_setting) }
	return out.str()
}

pub fn shell_values(names []string, snap ShellSnapshot) !map[string]string {
	if names.len > 256 || snap.allowed.len > 256 || snap.fallback.len > 4096
		|| !snap.user_known || !snap.system_known { return error(invalid_setting) }
	mut allowed := map[string]bool{}
	for n in snap.allowed {
		if !setting_name(n) { return error(invalid_setting) }
		allowed[n.to_upper()] = true
	}
	user := registry_text(snap.user,allowed)!
	system := registry_text(snap.system,allowed)!
	mut all := map[string]string{}
	for k,v in snap.fallback {
		k2 := k.to_upper()
		if k2 !in allowed { continue }
		if k2 in all || v.len > 32768 || v.contains('\x00') { return error(invalid_setting) }
		all[k2] = v
	}
	for k,v in system { all[k] = v.text }
	for k,v in user { all[k] = v.text }
	mut result := map[string]string{}
	for name in names {
		key := name.to_upper()
		from := contracts.settings_source(snap.user_known,snap.system_known,setting_name(name) && key in allowed,
			key in user,key in system)
		if from == -1 { return error(invalid_setting) }
		if from == 0 { continue }
		item := if from == 1 { user[key] } else { system[key] }
		result[name] = if item.expand { expand_setting(item.text,all)! } else { item.text }
	}
	return result
}
