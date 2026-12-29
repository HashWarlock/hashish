module contracts

fn pi_wrong_model_step(api bool, provider bool, model bool) bool
	ensures
		result == (api && provider && model)
{
	bound := pi_identity(provider,api,model,true,false)
	return pi_export(true,pi_settle(bound,true,false,true,false,true),true,true)
}

fn pi_rejection_step(usage bool) bool
	ensures
		!result
{
	return pi_export(true,pi_settle(true,true,false,true,true,usage),true,true)
}

fn pi_lost_grant_step(active bool, now bool) bool
	ensures
		result == (active && now)
{
	start := pi_input(1,false,active,false,0,0)
	return pi_export(now,pi_settle(start,now,false,true,false,true),true,true)
}

fn pi_duplicate_step(failed bool) bool
	ensures
		!result
{
	once := pi_settle(true,true,false,true,failed,true)
	return pi_settle(true,true,once >= 2,true,failed,true) != 0
}

fn pi_classifier_step(sequence int) bool
	ensures
		result == (sequence == 0)
{
	return pi_input(2,true,true,false,0,sequence) && !pi_input(2,false,true,false,0,sequence)
}

fn pi_early_meter_step(current bool) bool
	ensures
		!result
{
	return pi_export(current,pi_settle(true,current,false,false,false,true),false,true)
}
