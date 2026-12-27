module engine

import hashish.internal.durable
import hashish.internal.extensions
import hashish.internal.keystore
import hashish.internal.model { ModelDeferred }
import json2

// Keep secret-bearing callbacks and worker validation out of the durable
// reducer. A UUID is the sole on-disk reference to an OS keystore item.
fn summary_adapter(cfg durable.TurnCompaction) extensions.Manifest {
	return extensions.summary_worker(cfg.provider,cfg.model_id,cfg.deferred_api,cfg.max_polls)
}

fn decode_turn_summary(cfg durable.TurnCompaction, raw string) !json2.Any {
	worker := summary_adapter(cfg)
	return worker.summary_reply(raw) or {
		if err is ModelDeferred {
			if cfg.deferred_api != '' { worker.check_job(err.private_job,cfg.model_id)! }
		}
		return err
	}
}

fn load_turn_summary(cfg durable.TurnCompaction, scope string) !json2.Any {
	return summary_adapter(cfg).check_job(keystore.load_job(scope)!,cfg.model_id)!
}

pub fn turn_summary_driver() durable.TurnSummaryDriver {
	return durable.TurnSummaryDriver{
		decode:decode_turn_summary
		store:keystore.store_job
		load:load_turn_summary
		erase:keystore.erase_job
	}
}
