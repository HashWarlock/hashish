module contracts

pub fn ssh_admit(bound bool, allowed bool, same_host bool, same_client bool, port int) bool
	ensures
		result == (bound && allowed && same_host && same_client && port > 0 && port < 65536)
		!result || (same_host && same_client && allowed)
		!result || (port >= 1 && port <= 65535)
{
	return bound && allowed && same_host && same_client && port > 0 && port < 65536
}

pub fn ssh_budget(elapsed i64, output int, diagnostic int) bool
	ensures
		result == (elapsed >= 0 && elapsed < 12000 && output >= 0 && output <= 64
			&& diagnostic >= 0 && diagnostic <= 32768)
		!result || (output + diagnostic <= 32832 && output + diagnostic >= 0)
{
	return elapsed >= 0 && elapsed < 12000 && output >= 0 && output <= 64
		&& diagnostic >= 0 && diagnostic <= 32768
}

pub fn ssh_result(admitted bool, current bool, same_host bool, same_client bool, status int, expected bool) bool
	ensures
		result == (admitted && current && same_host && same_client && status == 0 && expected)
		!result || (admitted && current && same_host && same_client)
		!result || (status == 0 && expected)
{
	return admitted && current && same_host && same_client && status == 0 && expected
}
