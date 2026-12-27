module contracts

// Retain authority across both the hold and the subsequent call. The
// caller cannot turn a mismatched worker into a page by retrying the ack.
pub fn telemetry_binding_step(worker bool, host bool, peer bool, role bool, bind bool, collect bool, call i64) bool
	ensures
		result == (worker == host && peer && role && bind && collect && call == 0)
{
	hello := ingest_transition(true,1,1,ingest_admit(worker,host,peer,true,bind))
	hold := ingest_transition(true,hello,2,ingest_admit(worker,host,true,role,bind))
	ack := ingest_transition(true,hold,4,bind)
	stage := ingest_transition(true,ack,5,collect)
	return ingest_request(stage == 4,0,0,0,call)
}

pub fn telemetry_sender_step(bound bool, grant bool, pending bool, active bool) int
	ensures
		(result == 2) == (bound && grant && pending && !active)
		(result == 1) == ((!bound || !grant) && pending && !active)
		(result == 3) == active
{
	hello := ingest_transition(false,1,1,true)
	ready := ingest_transition(false,hello,3,bound)
	return ingest_delivery(ready == 4,grant,pending,active)
}

// The first call ID is reused after reconnect. A late receipt cannot settle
// the next ticket, even if its counts and call ID would otherwise match.
pub fn telemetry_epoch_step(current i64, arrival i64, active bool, sent int, written i64, dropped i64) bool
	ensures
		!result || (arrival == current && current > 0 && active)
		!result || (written >= 0 && dropped >= 0 && written + dropped == sent)
		result == (arrival == current && current > 0 && active && sent >= 0 && sent <= 1000 &&
			written >= 0 && written <= sent && dropped == sent - written)
{
	eligible := ingest_current(current,arrival,4)
	return ingest_ack(eligible && active,0,0,sent,written,dropped)
}

pub fn telemetry_settled_step(call i64, sent int, written i64, dropped i64) bool
	ensures
		!result
{
	ok := ingest_ack(true,call,call,sent,written,dropped)
	return ok && ingest_ack(!ok,call,call,sent,written,dropped)
}

pub fn telemetry_trace_step(isolated bool, exact bool, empty bool, call i64, last i64) bool
	ensures
		result == (isolated && exact && empty && call > last && last >= -1 && call <= 9007199254740991)
{
	admitted := revision_envelope(7,isolated,empty,exact)
	return remote_method(admitted,4,1,0,last,call,0)
}
