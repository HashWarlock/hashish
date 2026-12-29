module contracts

fn prompt_project_before_user(project bool, user bool) bool
	ensures
		result
{
	first := prompt_candidate(true,project,user,false)
	second := prompt_candidate(false,project,user,first == 1)
	return (first == 1) == project && (second == 1) == (user && !project)
		&& (second == 2) == (project && user)
}

fn prompt_double_fill(first int, second int) int
	ensures
		result == -1 || (result == first + second && first >= 0 && second >= 0 && result <= 262144)
		(result >= 0) == (first >= 0 && first <= 262144 && second >= 0 && second <= 262144 - first)
{
	return prompt_fill_size(prompt_fill_size(0,first),second)
}

fn prompt_span_order(a int, b int, c int, d int, limit int) bool
	ensures
		result == (a >= 0 && a < b && b <= c && c < d && d <= limit && limit <= 65536)
{
	return prompt_chip(0,a,b,limit,true) && prompt_chip(b,c,d,limit,true)
}
