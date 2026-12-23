module guidance

import hashish.internal.contracts
import hashish.internal.model { sorted_keys, strings_any }
import json2

const stage_topic = {
	'plan':    'risk'
	'design':  'architecture'
	'build':   'development'
	'verify':  'assessment'
	'release': 'change'
	'operate': 'monitoring'
	'respond': 'incident'
	'retire':  'sanitization'
}

const node_topic = {
	'input':    'validation'
	'context':  'source'
	'security': 'authorization'
	'agent':    'delegation'
	'output':   'projection'
	'exit':     'completion'
	'handoff':  'handoff'
}

// An exact word is a reason to investigate, never evidence of compliance.
// Only these local categories leave the classifier, never a matched excerpt.
const vocabulary = words()

fn words() map[string]string {
	groups := {
		'personal':      'pii phi personal privacy biometric biometrics gdpr hipaa'
		'sensitive':     'cui fci pci confidential restricted classified sensitive secret secrets'
		'identity':      'identity account accounts authentication sso mfa oidc login signin'
		'privileged':    'admin administrator privileged root sudo superuser'
		'authorization': 'permissions authorization roles rbac abac access'
		'bearer':        'oauth oauth2 bearer token tokens jwt'
		'credential':    'credential credentials password passwords keychain vault'
		'network':       'network internet public api endpoint endpoints http https tls connector connectors'
		'egress':        'publish export outbound disclosure share sharing upload'
		'storage':       'storage persistence database db disk sqlite mongodb neo4j backup backups'
		'supplier':      'dependency dependencies package packages supplier vendor vendors sbom npm library'
		'provenance':    'provenance attestation attestations'
		'integrity':     'digest integrity checksum signature signed'
		'change':        'deployment deploy rollback migration release update updates'
		'monitoring':    'monitoring observability alert alerts telemetry'
		'incident':      'incident incidents breach compromise ransomware'
		'recovery':      'restore recovery outage availability resilience failover'
		'vulnerability': 'vulnerability vulnerabilities flaw flaws cve patch remediation'
		'audit':         'audit logs logging trace traces'
		'delegation':    'agent agents skill skills tool tools mcp extension worker'
		'json':          'json'
		'source':        'context evidence catalog'
	}
	mut result := map[string]string{}
	for signal, terms in groups {
		for term in terms.fields() { result[term] = signal }
	}
	return result
}

fn recognize(text string, mut signals map[string]bool) {
	lower := text.to_lower_ascii()
	mut start := 0
	for i in 0 .. lower.len + 1 {
		if i < lower.len && lower[i].is_alnum() { continue }
		if i > start {
			if signal := vocabulary[lower[start..i]] { signals[signal] = true }
		}
		start = i + 1
	}
}

struct Implication {
	premises []string
	adds     string
}

// Each implication adds a review topic. Compound premises must all hold.
const implications = [
	Implication{['handoff'], 'delegation'},
	Implication{['handoff'], 'source'},
	Implication{['handoff'], 'egress'},
	Implication{['projection'], 'egress'},
	Implication{['source'], 'provenance'},
	Implication{['delegation'], 'authorization'},
	Implication{['privileged'], 'identity'},
	Implication{['bearer'], 'credential'},
	Implication{['credential'], 'identity'},
	Implication{['credential'], 'sensitive'},
	Implication{['identity'], 'authorization'},
	Implication{['personal'], 'sensitive'},
	Implication{['sensitive'], 'authorization'},
	Implication{['authorization'], 'audit'},
	Implication{['egress', 'sensitive'], 'disclosure'},
	Implication{['network', 'sensitive'], 'transport-protection'},
	Implication{['storage', 'sensitive'], 'storage-protection'},
	Implication{['supplier'], 'integrity'},
	Implication{['change'], 'integrity'},
	Implication{['integrity'], 'provenance'},
	Implication{['monitoring'], 'audit'},
	Implication{['completion'], 'audit'},
	Implication{['incident'], 'recovery'},
	Implication{['incident'], 'audit'},
	Implication{['json'], 'validation'},
]

struct Closure {
	known       map[string]bool
	derivations []json2.Any
	iterations  int
}

const max_iterations = 8

// Read only the previous round's set. This makes the number of rounds and
// first derivation independent of the order of the submitted facts.
fn expand(seeds map[string]bool) !Closure {
	mut known := seeds.clone()
	mut trace := []json2.Any{}
	for round in 1 .. max_iterations + 1 {
		mut pending := map[string][]string{}
		for rule in implications {
			if rule.adds !in known && rule.adds !in pending && rule.premises.all(it in known) {
				pending[rule.adds] = rule.premises
			}
		}
		before := known.len
		for topic in sorted_keys(pending.keys()) {
			known[topic] = true
			trace << json2.Any({
				'round':  json2.Any(round)
				'from':   strings_any(pending[topic])
				'signal': topic
			})
		}
		step := contracts.guidance_step(before, known.len, round)
		if step < 0 { break }
		if step == 0 { return Closure{known, trace, round} }
	}
	return error('Standards guidance did not converge')
}
