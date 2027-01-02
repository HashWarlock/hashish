module contracts

fn worker_ask_demotion(own int, target int, final_rank int, live bool) bool
	ensures
		!result || final_rank >= 2
{
	accepted := worker_ask(true, live, own, target)
	return accepted && worker_ask(true, live, own, final_rank)
}

fn worker_ask_non_transferable(signed_worker bool, named bool, origin bool, question bool) bool
	ensures
		!result
{
	foreign := request_worker(signed_worker, false, named)
	return worker_request_access(foreign, true, true, question, origin)
}

fn worker_ask_legacy_retry(keyed bool, same_call bool) bool
	ensures
		!result
{
	matched := worker_receipt(keyed, false, false, same_call)
	return matched && worker_request_access(true, true, true, false, false)
}

fn worker_reply_removed(question bool, resolved bool, task bool, valid bool) int
	ensures
		result == 0
{
	queued := request_pending(true, true, true, false)
	return request_payload(queued, false, true, question, task, resolved, valid)
}

fn worker_reply_departed(origin bool, closed bool, task bool) int
	ensures
		result == 0
{
	queued := request_pending(origin, true, closed, true)
	return request_payload(queued, true, true, false, task, true, true)
}

fn worker_reply_retry(failed_gone bool, gone bool, later_gone bool) int
	ensures
		result == 2 || result == 3
		(result == 3) == gone
{
	pending := request_ack(1, true, false, failed_gone)
	sent := request_ack(pending, true, true, gone)
	return request_ack(sent, true, true, later_gone)
}

fn worker_reply_stale(gone bool, task bool, resolved bool) int
	ensures
		result == 0
{
	delivered := request_ack(1, true, true, gone)
	replayed := request_ack(delivered, false, true, !gone)
	return request_payload(replayed == 1, true, true, false, task, resolved, true)
}

fn worker_reply_status_only(queued bool, retained bool, resolved bool, valid bool) int
	ensures
		result == 0 || result == 1
{
	return request_payload(queued, retained, true, false, false, resolved, valid)
}
