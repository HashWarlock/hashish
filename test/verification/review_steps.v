module contracts

pub fn review_gone_step(units int, start int, end int, inserted int) bool
	ensures
		result
{
	if start < 0 || end <= start || !review_change(start,end,0,units) { return true }
	lo,hi,gone := review_range(start,end,false,start,end,0,units)
	next := start + (units - end)
	if !review_change(start,start,inserted,next) { return true }
	a,b,deleted := review_range(lo,hi,gone,start,start,inserted,next)
	return a == 0 && b == 0 && deleted
}

pub fn review_fold_step(held int, current int) bool
	ensures
		result
{
	if current < 1 || current >= 2147483647 { return true }
	return review_base(held,current,current) == (held == current)
}

pub fn review_retry_step(count int, epoch i64, fresh i64) bool
	ensures
		result
{
	if review_route(true,false,true,false,count) != 3 { return true }
	return review_route(true,false,true,true,count) == 2 && review_route(true,true,false,false,0) == 1
		&& review_route(false,true,true,true,count) == 0
		&& !review_release(false,epoch,fresh)
		&& (fresh == epoch || !review_release(true,epoch,fresh))
}

pub fn review_expiry_step(when i64, epoch i64) bool
	ensures
		result
{
	return !review_access(true,true,true,false,true,false,true,true,when,when,epoch)
		&& !review_access(true,true,false,true,true,false,true,true,0,when,epoch)
		&& !review_access(true,true,true,false,true,false,true,false,0,when,epoch)
}

// Reading alone cannot authorize a write. Even an admin needs positive
// context authorization for a mention and loses access at the deadline.
pub fn document_worker_roles_step(rank int, epoch i64, now i64, until i64) bool
	ensures
		result
{
	return !document_worker_allowed(rank,4,true,true,true,false,true,epoch,now,until)
		&& !document_worker_allowed(rank,1,true,true,true,true,true,epoch,until,until)
		&& (rank >= 2 || !document_worker_allowed(rank,2,true,true,true,true,true,epoch,now,until))
		&& (rank >= 3 || !document_worker_allowed(rank,3,true,true,true,true,true,epoch,now,until))
}

pub fn document_worker_recheck_step(held i64, fresh i64, same bool, now i64, until i64) bool
	ensures
		result
{
	live := document_worker_allowed(4,4,true,true,true,true,same,fresh,now,until)
	ok := document_worker_held(live,same,fresh,held,now,until)
	return !ok || (review_release(live,held,fresh) && same && now >= 0 && now < until)
}

pub fn document_worker_batch_step(count int, id bool, name bool, workspace bool, markdown bool) bool
	ensures
		result
{
	if !document_tool_shape(4,id,name,workspace,markdown,true,count) { return true }
	return document_batch(true,count) && id && !workspace && !name && !markdown
}

// Losing Write or changing the epoch suspends the stored editor.
// Seeing the document or having once typed in it conveys no new right.
pub fn reader_withdraw_step(saved bool, write bool, epoch bool, rev int) bool
	ensures
		result
{
	mode := document_mode(true,true,write,epoch,saved)
	if !write || !epoch {
		return mode == 1 && !document_mode_change(mode,rev,rev,true)
			&& !document_mode_change(mode,rev,rev,false)
	}
	return (mode == 3) == saved
}

pub fn reader_ack_step(requested bool, current int, expected int) bool
	ensures
		result
{
	now := document_mode(true,true,true,true,!requested)
	if !document_mode_change(now,expected,current,requested) { return true }
	next := document_mode(true,true,true,true,requested)
	return current == expected && current > 0 && now != next
		&& !document_mode_change(next,current,current,requested)
}
