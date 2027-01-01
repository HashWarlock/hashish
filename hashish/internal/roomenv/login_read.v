module roomenv

import encoding.utf8
import hashish.internal.contracts

// Host-supplied results for one authorized, nonsecret read. Never inspect
// process state or run startup files here. The host confirms the completion
// marker separately from process completion. Records include the final LF.
pub struct LoginAttempt {
pub:
	completed bool
	marker    bool
	trace     string
	records   map[string]string
}

pub struct LoginRead {
pub:
	kind    string
	attempt int
	files   []string
	folders []string
	values  map[string]string
}

// Merge the first complete attempt with the known startup files. Only
// zsh reports file paths. Never interpret command output from other shells.
pub fn login_read(shell string, home string, env map[string]string, allowed []string,
	first LoginAttempt, retry LoginAttempt) !LoginRead {
	plan := shell_plan(shell, home, env)!
	attempt := contracts.settings_attempt(plan.kind == 'nu', first.completed && first.marker,
		retry.completed && retry.marker)
	if attempt < 0 { return error(invalid_setting) }
	if attempt == 0 { return LoginRead{kind: 'skipped'} }
	selected := if attempt == 1 { first } else { retry }
	if allowed.len > 256 || selected.records.len > 256 { return error(invalid_setting) }
	mut values := map[string]string{}
	for name in allowed {
		if !setting_name(name) || name[0].is_digit() { return error(invalid_setting) }
		raw := selected.records[name] or { continue }
		value := if raw.ends_with('\n') { raw[..raw.len - 1] } else { raw }
		if value.len > 32768 || value.contains('\x00') || !utf8.validate_str(value) {
			return error(invalid_setting)
		}
		values[name] = value
	}
	mut files := if plan.kind == 'zsh' { shell_sources(selected.trace)! } else { []string{} }
	for path in plan.files {
		if path !in files { files << path }
	}
	return LoginRead{'shell', attempt, files, plan.folders, values}
}

// Confirm absence using the trusted adapter's status. Do not match a
// localized diagnostic or carry the process output into an error.
pub struct RegistryRead {
pub:
	completed bool
	code      int
	missing   bool
	text      string
}

fn (r RegistryRead) result() !string {
	return match contracts.settings_registry(r.completed, r.code, r.missing) {
		1 { r.text }
		0 { '' }
		else { error(invalid_setting) }
	}
}

pub fn registry_read(names []string, user RegistryRead, system RegistryRead,
	fallback map[string]string, allowed []string) !map[string]string {
	user_text := user.result()!
	system_text := system.result()!
	return shell_values(names, ShellSnapshot{user_text, system_text, true, true, fallback, allowed})!
}
