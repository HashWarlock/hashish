module delivery

import hashish.internal.contracts
import hashish.internal.model { field, str_field, strings_any }
import json2

fn policy() json2.Any {
	return {
		'authenticationRequired': json2.Any(true)
		'publicGatewayRequired':  true
		'tlsForPublicOrMtls':     true
		'maxCritical':            0
		'minTests':               1
		'maxFailed':              0
		'minCoverage':            contracts.delivery_min_coverage
		'maxLatencyMs':           contracts.delivery_max_latency_ms
	}
}

fn protocol_test(protocol string) string {
	return match protocol {
		'http' {
			'Check method, path, status and response schema for each operation and reject undeclared methods.'
		}
		'graphql' {
			'Test field authorization, variable coercion and partial responses with errors.'
		}
		'grpc' {
			'Test descriptor compatibility, deadline cancellation and status propagation through the route.'
		}
		'event' {
			'Replay a duplicate event and verify acknowledgement, idempotency and failed delivery handling.'
		}
		'soap' {
			'Check the request envelope, response namespace and fault against the WSDL binding.'
		}
		else { 'Test upgrade rejection, frame bounds, session expiry and reconnect behavior.' }
	}
}

fn auth_test(auth string) string {
	return match auth {
		'oauth2' { 'Reject expired or incorrectly scoped access tokens.' }
		'oidc' { 'Verify issuer, audience and expiry and reject an untrusted issuer.' }
		'api-key' { 'Check key scope and demonstrate revocation with a synthetic key.' }
		'mtls' { 'Reject untrusted, expired or mismatched client certificates.' }
		else { 'Configure an identity mechanism and test that anonymous traffic is denied.' }
	}
}

struct Assessment {
	security json2.Any
	quality  json2.Any
	exit     json2.Any
	ready    bool
	issues   []json2.Any
}

struct Check {
	stage  string
	name   string
	passed bool
	code   string
	action string
}

// Assess every measurement even after a failure, so the owner gets the
// complete set of remediations in one deterministic report.
fn assess(count int, gateway GatewayPlan, backend BackendPlan, security map[string]json2.Any,
	quality map[string]json2.Any) Assessment {
	auth := str_field(security, 'auth')
	critical := field(security, 'critical').int()
	coverage := field(quality, 'coverage').int()
	tests := field(quality, 'tests').int()
	failed := field(quality, 'failed').int()
	latency := field(quality, 'latencyMs').int()
	identity_ok, critical_ok := contracts.delivery_security(auth, critical)
	gateway_ok, tls_ok := contracts.delivery_transport(gateway.exposed, gateway.kind != 'none',
		gateway.tls, auth == 'mtls')
	observed, clean := contracts.delivery_tests(tests, failed)
	coverage_ok, latency_ok := contracts.delivery_metrics(coverage, latency)
	mapped := contracts.delivery_mappings(count, gateway.routes.count(count), backend.bindings.count(count))
	ready := contracts.delivery_exit(mapped, gateway_ok, tls_ok, identity_ok, critical_ok, observed,
		clean, coverage_ok, latency_ok)
	checks := [
		Check{'security', 'gateway', gateway_ok, 'gateway-required', 'Add a reviewed gateway for this public service or restrict the service to private traffic.'},
		Check{'security', 'tls', tls_ok, 'tls-required', 'Enable TLS for public or mutual TLS traffic and verify peer identities before release.'},
		Check{'security', 'authentication', identity_ok, 'auth-required', 'Configure authentication and test that unauthorized requests are denied.'},
		Check{'security', 'critical', critical_ok, 'critical-findings', 'Remediate critical findings and submit a fresh assessment showing zero remaining.'},
		Check{'quality', 'tests', observed, 'tests-required', 'Run the contract and integration tests and report at least one test result.'},
		Check{'quality', 'failures', clean, 'tests-failed', 'Fix failing tests and rerun the complete suite on this version.'},
		Check{'quality', 'coverage', coverage_ok, 'coverage-low', 'Add tests for uncovered behavior and measure at least 80 percent coverage.'},
		Check{'quality', 'latency', latency_ok, 'latency-high', 'Profile the slow path and repeat the same workload until latency is at most 500 ms.'},
		Check{'exit', 'mappings', mapped, 'mapping-incomplete', 'Check that each operation has exactly one route selector and one backend binding.'},
	]
	mut issues := []json2.Any{}
	mut security_checks := map[string]json2.Any{}
	mut quality_checks := map[string]json2.Any{}
	mut criteria := map[string]json2.Any{}
	for check in checks {
		criteria[check.name] = check.passed
		if check.stage == 'security' { security_checks[check.name] = check.passed }
		if check.stage == 'quality' { quality_checks[check.name] = check.passed }
		if !check.passed {
			issues << json2.Any({
				'stage':  json2.Any(check.stage)
				'code':   check.code
				'action': check.action
			})
		}
	}
	return Assessment{
		security: json2.Any({
			'schema':   json2.Any('hashish.delivery-security/v1')
			'auth':     auth
			'critical': critical
			'checks':   security_checks
			'ready':    identity_ok && critical_ok && gateway_ok && tls_ok
		})
		quality:  json2.Any({
			'schema':     json2.Any('hashish.delivery-quality/v1')
			'coverage':   coverage
			'tests':      tests
			'failed':     failed
			'latencyMs':  latency
			'checks':     quality_checks
			'validation': strings_any([backend.recipe.test, protocol_test(gateway.protocol),
				auth_test(auth)])
			'ready':      observed && clean && coverage_ok && latency_ok
		})
		exit:     json2.Any({
			'schema':   json2.Any('hashish.delivery-exit/v1')
			'criteria': criteria
			'ready':    ready
		})
		ready:    ready
		issues:   issues
	}
}
