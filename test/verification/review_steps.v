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
