module roomroles

import hashish.internal.contracts

// A policy entry holds the contributing layers. Only the effective
// refusal is part of the catalog's identity. An applying lock counts.
pub struct CreationPolicy {
pub:
	invalid string
	blocked string
	listed  string
	gate    string
	locked  string
}

pub struct CreationLimit {
pub:
	code int
	by   string
}

pub fn (p CreationPolicy) effective() !CreationLimit {
	for layer in [p.invalid, p.blocked, p.listed, p.gate, p.locked] {
		if layer !in ['', 'admin', 'organization', 'pi'] { return error('invalid/policyLayer') }
	}
	active_lock := if p.gate != '' { p.gate } else { p.locked }
	code := contracts.creation_policy(p.invalid != '', p.blocked != '', p.listed != '', active_lock != '')
	return CreationLimit{code, ['', p.invalid, p.blocked, p.listed, active_lock][code]}
}

// Audience 0 plugin only, 1 all, 2 people, 3 agents. The two minimum
// roles are independent. A worker also needs an agent-facing tick.
pub struct CreationKind {
pub:
	name       string
	audience   int
	people     int
	agents     int
	agent_tick bool
	workspace  bool
	leaf       bool
	session    bool
	below      bool
	single     bool
}

pub const creation_reasons = ['', 'policyInvalid', 'policyNoMake', 'policyNotListed', 'policyLocked',
	'mayNotMake', 'makePeopleOnly', 'makeAgentsNoUse', 'leafHoldsNoWorkspaces', 'appliesOnlyBelow',
	'makeNeedsRung', 'oneHere']

pub fn (k CreationKind) refusal(limit CreationLimit, rank int, worker bool, children bool, occupied bool) int {
	needs := if worker { k.agents } else { k.people }
	return contracts.creation_refusal(limit.code, k.audience, worker, rank, needs, k.workspace || k.agent_tick,
		k.workspace, k.below, children, k.single, occupied)
}

pub struct CreationCatalog {
pub:
	kinds  []CreationKind
	limits map[string]CreationLimit
}

// Build from registrations rather than relying on their insertion order.
// Ignore restrictions for absent kinds until those kinds are installed.
pub fn creation_catalog(kinds []CreationKind, limits map[string]CreationLimit) !CreationCatalog {
	mut items := kinds.clone()
	items.sort(a.name < b.name)
	mut filtered := map[string]CreationLimit{}
	for i, k in items {
		if k.name == '' || (i > 0 && items[i - 1].name == k.name) || k.audience !in [
			0,
			1,
			2,
			3,
		]
			|| (k.workspace && (k.below || k.single)) || (!k.workspace && (k.leaf || k.session))
			|| (k.audience != 0 && (k.people !in [1, 2, 3, 4] || k.agents !in [1, 2, 3, 4])) {
			return error('invalid/makeCatalog')
		}
		if limit := limits[k.name] {
			if limit.code !in [1, 2, 3, 4] || limit.by !in ['admin', 'organization', 'pi'] || k.workspace {
				return error('invalid/makePolicy')
			}
			filtered[k.name] = limit
		}
	}
	return CreationCatalog{items, filtered}
}

pub fn (c CreationCatalog) holds(here string) bool {
	for k in c.kinds {
		if k.name == here { return k.workspace && !k.leaf }
	}
	return false
}

pub fn (c CreationCatalog) offers(here string, rank int, worker bool, occupied map[string]bool) []string {
	mut result := []string{}
	children := c.holds(here)
	for k in c.kinds {
		if k.refusal(c.limits[k.name], rank, worker, children, occupied[k.name]) == 0 {
			result << k.name
		}
	}
	return result
}

pub struct CreationChanges {
pub:
	reload bool
	names  []string
}

// A different registration invalidates all consumers. Otherwise return
// only those names whose decision or policy layer changed, in stable order.
pub fn (c CreationCatalog) changes(next CreationCatalog) CreationChanges {
	if c.kinds.len != next.kinds.len { return CreationChanges{ reload: true } }
	mut names := []string{}
	for i, k in c.kinds {
		a := c.limits[k.name]
		b := next.limits[k.name]
		match contracts.creation_change(k == next.kinds[i], a.code == b.code, a.by == b.by) {
			2 { return CreationChanges{ reload: true } }
			1 { names << k.name }
			else {}
		}
	}
	return CreationChanges{false, names}
}
