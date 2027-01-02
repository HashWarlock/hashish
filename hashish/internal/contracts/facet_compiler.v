module contracts

// A direct factory can only replace a linked server. An approved binary
// stays in the same checkout and retains its original command table.
pub fn fixture_server_edit(compiled bool, binary bool, same_root bool, same_plugin bool,
	same_methods bool, changed bool) bool
	ensures
		!result || compiled == binary
		result == ((!compiled && !binary) || (compiled && binary && same_root && same_plugin && same_methods && changed))
		!result || !compiled || (same_methods && same_plugin && same_root && changed)
{
	if compiled != binary { return false }
	if !compiled { return true }
	return same_root && same_plugin && same_methods && changed
}

// Exactly one host shape. A worker may reserve its final method for the
// prompt. A command facet cannot also acquire a tool or a prompt.
pub fn fixture_compile_methods(worker bool, server bool, tools int, commands int, sections bool) bool
	ensures
		!result || worker != server
		!result || (tools >= 0 && tools <= 32 && commands >= 0 && commands <= 32)
		!result || !sections || (worker && tools <= 31 && commands == 0)
		!result || !server || (tools == 0 && !sections && commands > 0)
		result == ((worker && !server && commands == 0 &&
			((!sections && tools > 0 && tools <= 32) || (sections && tools >= 0 && tools < 32))) ||
			(server && !worker && !sections && tools == 0 && commands >= 1 && commands <= 32))
{
	if worker == server { return false }
	if server { return !sections && tools == 0 && commands > 0 && commands <= 32 }
	if commands != 0 { return false }
	if sections { return tools >= 0 && tools < 32 }
	return tools >= 1 && tools <= 32
}

// Keep the compiler and both pipes under one deadline. A revoked build
// must never publish, even if the compiler has already returned success.
pub fn fixture_compile_poll(elapsed_ms i64, output int, approved bool) bool
	ensures
		result == (elapsed_ms >= 0 && elapsed_ms < 120000 && output >= 0 && output <= 262144 && approved)
		!result || (approved && output <= 262144)
{
	if !approved || elapsed_ms < 0 || elapsed_ms >= 120000 { return false }
	return output >= 0 && output <= 262144
}

pub fn fixture_compile_result(code int, bytes int, granted bool, snapshot bool, clean bool) bool
	ensures
		result == (code == 0 && bytes > 0 && bytes <= 16777216 && granted && snapshot && clean)
		!result || (granted && clean)
		!result || (snapshot && code == 0 && bytes > 0)
{
	if !granted || !snapshot || !clean || code != 0 { return false }
	return bytes > 0 && bytes <= 16777216
}
