module testing

import hashish.internal.contracts
import hashish.internal.model
import sync

// The factory cache and the installed instance have different lifetimes.
// Transfer a mark just once, before calling linked code. A rejected setup
// leaves no strong reference in the cached factory. Reusing the factory
// cannot make a replacement appear to be the original instance.
@[heap]
struct SwapTransfer {
	gate &sync.Mutex = sync.new_mutex()
mut:
	pending []&contracts.GenerationMark
}

fn (o HotSwapOffer) transfer(kind string) !&SwapTransfer {
	if o.facet.kind != kind { return error(unavailable) }
	return o.receipt
}

fn (mut t SwapTransfer) take() ?&contracts.GenerationMark {
	t.gate.lock()
	defer { t.gate.unlock() }
	if t.pending.len == 0 { return none }
	mark := t.pending[0]
	t.pending.delete(0)
	return mark
}

pub fn (o HotSwapOffer) server_factory(load ServerFactory) !ServerFactory {
	mut handoff := o.transfer('server')!
	return fn [mut handoff, load] (rt Runtime) !ServerFacet {
		mark := handoff.take()
		facet := load(rt)!
		return ServerFacet{ ...facet, mark: mark }
	}
}

pub fn (o HotSwapOffer) worker_factory(load WorkerFactory) !WorkerFactory {
	mut handoff := o.transfer('worker')!
	return fn [mut handoff, load] (rt Runtime) !WorkerFacet {
		mark := handoff.take()
		facet := load(rt)!
		return WorkerFacet{ ...facet, mark: mark }
	}
}

// Mount only the reviewed digest for this offer. The underlying page
// still checks its own live permission before loading and after rendering.
pub fn (o HotSwapOffer) web_loader(digest string, load WebLoader) !WebLoader {
	if !model.valid_digest(digest) { return error(unavailable) }
	mut handoff := o.transfer('web')!
	plugin := o.facet.plugin
	return fn [mut handoff, load, plugin, digest] (actor Actor, script WebScript) WebSetup {
		if script.digest != digest || script.plugin != plugin {
			return WebSetup{ failed: ['Component unavailable'] }
		}
		mark := handoff.take()
		result := load(actor, script)
		component := result.component or { return result }
		return WebSetup{ ...result, component: WebComponent{ ...component, mark: mark } }
	}
}
