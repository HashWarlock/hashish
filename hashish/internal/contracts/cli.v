module contracts

// Activity and telemetry share principal and trace filters. Only activity
// has a detail limit, and only telemetry can change the output format.
pub fn cli_command(command string) (arity int, scope int)
	ensures
		arity >= -1 && arity <= 2
		(arity == 1) == (command == 'run')
		(arity == 2) == (command == 'rules' || command == 'credential')
		(arity == -1) == (scope == 0)
		scope >= 0 && scope <= 5
		(scope == 1) == (command == 'credential' || command == 'login' || command == 'logout' || command == 'whoami'
			|| command == 'pin' || command == 'sync' || command == 'check' || command == 'standards' || command == 'pipeline')
		(scope == 2) == (command == 'review' || command == 'run'
			|| command == 'access' || command == 'skills' || command == 'harness-mcp' || command == 'map' || command == 'vroom')
		(scope == 3) == (command == 'activity')
		(scope == 4) == (command == 'telemetry')
		(scope == 5) == (command == 'rules')
{
	mut count := 0
	mut options := 0
	if command == 'login' || command == 'logout' || command == 'whoami' || command == 'pin'
		|| command == 'sync' || command == 'check' || command == 'standards' || command == 'pipeline' {
		options = 1
	} else if command == 'credential' {
		count = 2
		options = 1
	} else if command == 'run' {
		count = 1
		options = 2
	} else if command == 'rules' {
		count = 2
		options = 5
	} else if command == 'review' || command == 'access' || command == 'skills' || command == 'harness-mcp' || command == 'map' || command == 'vroom' {
		options = 2
	} else if command == 'activity' {
		options = 3
	} else if command == 'telemetry' {
		options = 4
	} else {
		count = -1
	}
	return count, options
}

// No command can take identity or approval from an option.
pub fn cli_option(scope int, key string, long_option bool, duplicate bool) bool
	ensures
		result == (long_option && !duplicate && scope >= 1 && scope <= 5
			&& (key == 'root' || (scope >= 2 && key == 'policy')
				|| (scope >= 3 && scope <= 4 && (key == 'trace' || key == 'user'))
				|| (scope == 3 && key == 'limit') || (scope == 4 && key == 'format') || (scope == 5 && key == 'stage')))
{
	if !long_option || duplicate || scope < 1 || scope > 5 {
		return false
	}
	if key == 'root' {
		return true
	}
	if key == 'policy' {
		return scope >= 2
	}
	if key == 'trace' || key == 'user' {
		return scope >= 3 && scope <= 4
	}
	return (scope == 3 && key == 'limit') || (scope == 4 && key == 'format') || (scope == 5 && key == 'stage')
}

pub fn cli_format(name string) (valid bool, prometheus bool)
	ensures
		valid == (name == 'json' || name == 'prometheus')
		prometheus == (name == 'prometheus')
		!prometheus || valid
{
	if name == 'prometheus' {
		return true, true
	}
	return name == 'json', false
}

// Zero means a rejected conversion. The audit report applies its own cap.
pub fn cli_number(value i64) int
	ensures
		result >= 0 && result <= 2147483647
		(result == 0) == (value < 1 || value > 2147483647)
		result == 0 || result == value
{
	if value <= 0 || value > 2147483647 {
		return 0
	}
	return int(value)
}
