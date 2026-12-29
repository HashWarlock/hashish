module contracts

fn wait_site_never_reads_suppressed(own bool, bytes int, line int, kept int, offered bool) bool
	ensures
		!result || (own && bytes > 0 && bytes <= 512 && line > 0 && kept >= 0 && kept < 3 && offered)
{
	return wait_frame(own, bytes, line, kept, offered) == 2
}

fn wait_site_after_limit(bytes int, line int, depth int) bool
	ensures
		!result
{
	return wait_frame(true, bytes, line, 3, true) == 2 || wait_excerpt(bytes, 5, depth)
}

fn wait_site_single_line(bytes int, line int, depth int) bool
	ensures
		!result || (line > 0 && bytes > 0 && bytes <= 1048576 && depth > 0)
{
	return wait_frame(true, 5, line, 0, true) == 2 && wait_excerpt(bytes, 0, 0)
		&& wait_excerpt(bytes, 1, depth)
}

fn wait_hooks_no_overlap(running bool, closing bool) bool
	ensures
		!result
{
	return (wait_hook_allowed(running, closing, true) && wait_hook_allowed(true, false, true))
		|| (wait_hook_allowed(running, closing, false) && wait_hook_allowed(true, true, true))
}

fn wait_hooks_reuse_after_join(start bool) bool
	ensures
		result == start
{
	return wait_hook_allowed(false, false, true) && wait_hook_allowed(true, false, false)
		&& !wait_hook_allowed(true, true, false) && wait_hook_allowed(false, false, start)
}

fn wait_trace_outer(safe bool, line i64, kept int) bool
	ensures
		!result
{
	return wait_trace_frame(true,safe,line,32,kept) || wait_trace_frame(true,safe,line,0,3)
		|| wait_trace_frame(false,safe,line,0,kept)
}

fn wait_trace_no_source(line int, depth int, kept int) bool
	ensures
		!result
{
	return wait_trace_frame(true,true,line,depth,kept)
		&& wait_frame(true,1,line,kept,false) == 2
}
