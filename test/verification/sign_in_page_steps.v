module contracts

fn provider_step_isolation() bool
	ensures
		result
{
	return !provider_page_match(true, true, true, false, true, false, true)
		&& !provider_page_match(true, true, true, true, false, false, true)
		&& !provider_page_match(true, true, true, true, true, true, false)
		&& provider_page_match(true, true, true, true, true, false, false)
}

fn provider_step_tab(browser bool) bool
	ensures
		result
{
	return provider_page_start(2, 2, browser, false) == 2
		&& provider_page_start(3, 1, true, true) == 0
		&& provider_page_start(3, 1, false, true) == 1
		&& provider_page_tab(true, true, false, false, true, true) == 0
		&& provider_page_tab(true, true, true, false, false, false) == 1
		&& provider_page_tab(true, true, false, true, false, false) == 2
		&& provider_page_tab(false, true, true, false, false, false) == 2
}

fn provider_step_cancel(rev bool) bool
	ensures
		result
{
	return !provider_page_event(true, true, rev, true, false)
		&& provider_page_event(true, true, rev, true, true)
		&& !provider_page_event(true, false, rev, false, true)
		&& !provider_page_delivery(false, true, true, true, 1, 1)
		&& !provider_page_delivery(true, true, true, true, 1, 2)
}

fn provider_step_request(size int) bool
	ensures
		result
{
	return provider_page_request(true, true, true, false, true, true, false, true, size) == 0
		&& provider_page_request(true, true, true, false, true, false, true, true, size) == 0
		&& provider_page_request(true, true, true, true, false, false, false, false, 0) == 1
		&& provider_page_request(true, true, true, false, true, true, true, true, 64) == 2
}

fn provider_step_question(size int) bool
	ensures
		result
{
	return !provider_page_answer(true, true, false, true, size, false, false)
		&& !provider_page_answer(true, true, true, true, size, true, false)
		&& provider_page_answer(true, true, true, true, 8, true, true)
		&& !provider_page_answer(true, true, true, false, 8, true, true)
}

fn provider_step_failure(show bool, again bool) bool
	ensures
		result
{
	return !provider_page_failure(false, again, !again)
		&& !provider_page_failure(show, again, again)
		&& !provider_retry_option(true, false, again)
		&& !provider_retry_option(false, again, true)
		&& provider_retry_option(true, true, true)
}

fn provider_step_observer(available bool, idle bool) bool
	ensures
		result
{
	return !provider_page_observer(available, false, true, idle, true)
		&& !provider_page_observer(available, true,
			provider_page_match(true, true, true, true, true, true, false), idle, true)
		&& !provider_page_observer(available, true, true, false, true)
		&& !provider_page_observer(available, true, true, idle, false)
		&& provider_page_observer(true, true, true, true, true)
}
