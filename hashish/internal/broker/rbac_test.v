module broker

import hashish.internal.catalog { load_catalog }
import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os

const rbac_registry = '{
	"productId":"dispatch","master":"master",
	"owners":["OWNER"],
	"roles":{"viewer":["read","find"],"inventory.editor":["edit","find"],"none":[]},
	"principals":{
		"OWNER":{"agents":["master"],"audit":false,"roles":[]},
		"USER":{"agents":["master","reader"],"audit":false,"roles":["viewer","inventory.editor"]},
		"WORKFLOW":{"agents":["master"],"workflowOnly":true,"audit":false,"roles":["viewer"]}
	},
	"agents":{"master":[],"reader":["read","find"],"delegate":["read","brief"],"writer":["edit"]},
	"skills":{
		"read":{"description":"Get one","steps":["context.get"]},
		"find":{"description":"Find records","steps":["context.query"]},
		"brief":{"description":"Assemble evidence","steps":["context.build"]},
		"edit":{"description":"Edit the room","steps":["vroom.write"]}
	},
	"tools":["context.get","context.query","context.build","vroom.write"],
	"productManagement":["vroom.write"],"toolchains":["v-native"],"mcps":["hashstack.harness"],
	"workflows":{"review":{}},"securityPacks":["builtin:nist"],"directives":[]
}'

fn rbac_policy(raw string) !map[string]json2.Any {
	return parse_json(raw.replace('OWNER', sha('owner')).replace('USER', sha('member'))
		.replace('WORKFLOW', sha('workflow')))!.as_map()
}

fn offered_aliases(b Broker, actor string) []string {
	return field(b.contract(actor).as_map(), 'tools').as_array().map(str_field(it.as_map(), 'name'))
}

fn test_roles_restrict_master_agents_and_workflow_delegates() ! {
	example := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	policy := rbac_policy(rbac_registry)!
	base := new_broker(example, policy)!
	aliases := role_skills(policy, sha('member'))
	assert aliases == ['edit', 'find', 'read']
	assert role_skills(policy, sha('workflow')) == ['find', 'read']
	for user in [sha('owner'), sha('absent'), ''] {
		assert role_skills(policy, user) == []string{}
	}
	member := base.restrict(aliases)
	assert offered_aliases(member, 'master') == aliases
	assert offered_aliases(member, 'reader') == ['find', 'read']
	assert offered_aliases(member, 'writer') == ['edit']
	assert offered_aliases(member, 'delegate') == ['read']
	assert member.permits('master', 'vroom.write')
	assert !member.permits('reader', 'vroom.write')
	assert !member.permits('master', 'context.build')
	assert !member.permits('unknown', 'context.get')
	assert member.authorize('delegate', 'read')!.steps == ['context.get']
	if _ := member.authorize('delegate', 'brief') {
		assert false
	}
	if _ := member.authorize('master', 'brief') {
		assert false
	}
	if _ := member.authorize('reader', 'edit') {
		assert false
	}
	// An owner with no assigned role has no implicit product capabilities.
	owner := base.restrict(role_skills(policy, sha('owner')))
	assert offered_aliases(owner, 'master') == []string{}
	assert !owner.permits('master', 'context.get')
	assert offered_aliases(base.restrict(['read']), 'master') == ['read']
	assert offered_aliases(member.restrict(['read', 'read', 'brief', 'unknown']), 'master') == ['read']
	assert offered_aliases(owner.restrict(['read']), 'master') == []string{}
	// Static planning still sees every declared worker and skill.
	assert member.skills.len == 4 && member.agents['delegate']! == ['read', 'brief']
	assert member.pin == base.pin && member.mcps == base.mcps
	assert offered_aliases(base, 'master') == ['brief', 'edit', 'find', 'read']
}

fn test_roles_do_not_override_security_or_change_legacy_grants() ! {
	example := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	policy := rbac_policy(rbac_registry.replace('"directives":[]',
		'"directives":[{"id":"lock","standard":"Policy","statement":"Block edits","requires":[],"deny":["vroom.write"],"denyIfMissing":[]}]'))!
	base := new_broker(example, policy)!
	scoped := base.restrict(role_skills(policy, sha('member')))
	assert scoped.controls.digest == base.controls.digest
	assert scoped.denied == base.denied
	assert offered_aliases(scoped, 'master') == ['find', 'read']
	for actor in ['master', 'writer'] {
		if _ := scoped.authorize(actor, 'edit') {
			assert false
		} else {
			assert err.msg().contains('vroom.write denied')
		}
	}
	mut legacy := rbac_policy(rbac_registry)!
	legacy.delete('roles')
	legacy.delete('owners')
	legacy['principals'] = parse_json('{"' + sha('member') + '":{"agents":["master"],"audit":false}}')!
	unscoped := new_broker(example, legacy)!
	assert role_skills(legacy, sha('member')).len == 0
	assert offered_aliases(unscoped, 'master') == ['brief', 'edit', 'find', 'read']
	assert offered_aliases(unscoped, 'reader') == ['find', 'read']
	assert unscoped.pin != new_broker(example, rbac_policy(rbac_registry)!)!.pin
}

fn test_invalid_rbac_policy_fails_during_registration() ! {
	example := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	for mutation in [
		['"viewer":["read","find"]', '"viewer":["missing"]'],
		['"none":[]', '"none":["unregistered"]'],
		['"none":[]', '"none":["read","read"]'],
		['"none":[]', '"none":"read"'],
		['"none":[]', '"none":[null]'],
		['"roles":[]', '"roles":["missing"]'],
		['"roles":[]', '"roles":["none","none"]'],
		['"roles":[]', '"roles":"viewer"'],
		['"roles":[]', '"roles":null'],
		['"roles":[]', '"grants":["find"]'],
		[',"roles":[]', ''],
		[',"roles":["viewer"]', ''],
		['"owners":["OWNER"]', '"owners":["WORKFLOW"]'],
		['"owners":["OWNER"]', '"owners":["' + sha('unknown') + '"]'],
		['"owners":["OWNER"]', '"owners":["OWNER","OWNER"]'],
		['"owners":["OWNER"]', '"owners":["owner"]'],
		['"owners":["OWNER"]', '"owners":[false]'],
		['"owners":["OWNER"]', '"owners":"OWNER"'],
		['"USER":{', '"invalid":{'],
		['"master","reader"', '"master","missing"'],
	] {
		bad := rbac_policy(rbac_registry.replace(mutation[0], mutation[1]))!
		if _ := new_broker(example, bad) {
			assert false, mutation.str()
		}
	}
	for role in ['', 'UPPER', 'bad name', 'a/b', '1role', 'x'.repeat(65)] {
		bad := rbac_policy(rbac_registry.replace('"none":[]', '"' + role + '":[]'))!
		if _ := new_broker(example, bad) {
			assert false, role
		}
	}
	mut policy := rbac_policy(rbac_registry)!
	policy.delete('roles')
	policy.delete('owners')
	if _ := new_broker(example, policy) {
		assert false, 'Principal roles require root roles'
	}
	policy['principals'] = json2.Any(map[string]json2.Any{})
	policy['owners'] = json2.Any([]json2.Any{})
	if _ := new_broker(example, policy) {
		assert false, 'Even an empty owners field requires roles'
	}
	policy['roles'] = json2.Any(map[string]json2.Any{})
	new_broker(example, policy)!
}

fn test_same_role_scope_distinguishes_revocation_and_explicit_empty() ! {
	example := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	base := new_broker(example, rbac_policy(rbac_registry)!)!
	first := base.restrict(['read', 'edit', 'find'])
	reordered := base.restrict(['find', 'read', 'edit', 'find'])
	assert first.same_role_scope(reordered)
	assert reordered.same_role_scope(first)
	assert !first.same_role_scope(base.restrict(['find', 'read']))
	assert !first.same_role_scope(base.restrict(['find', 'read', 'brief']))
	assert base.restrict([]).same_role_scope(first.restrict([]))
	assert !base.same_role_scope(base.restrict([]))
	assert !base.same_role_scope(base.restrict(base.skills.keys()))
	assert base.same_role_scope(base)
}
