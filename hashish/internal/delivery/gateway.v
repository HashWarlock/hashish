module delivery

import hashish.internal.model { field, sorted_keys, str_field }
import json2

// Both gateway routes and handlers address the same zero-based operation
// table. A repeated or out-of-range index invalidates the entire mapping.
struct Groups {
mut:
	entries map[string][]int
}

fn (g Groups) count(total int) int {
	mut seen := []bool{len: total}
	mut n := 0
	for _, indices in g.entries {
		if indices.len == 0 { return -1 }
		for i in indices {
			if i < 0 || i >= total || seen[i] { return -1 }
			seen[i] = true
			n++
		}
	}
	return n
}

fn (g Groups) rows(key string) []json2.Any {
	mut result := []json2.Any{}
	for name in sorted_keys(g.entries.keys()) {
		result << json2.Any({
			key:          json2.Any(name)
			'operations': g.entries[name].map(json2.Any(it))
		})
	}
	return result
}

struct GatewayPlan {
	kind     string
	family   string
	exposed  bool
	tls      bool
	protocol string
	service  string
	routes   Groups
}

fn gateway_plan(service string, data map[string]json2.Any, api ApiPlan) GatewayPlan {
	mut routes := Groups{}
	for op in api.operations { routes.entries[op.method] << op.index }
	return GatewayPlan{str_field(data, 'type'), str_field(data, 'family'), field(data, 'public').bool(), field(data, 'tls').bool(), api.protocol, service, routes}
}

fn (g GatewayPlan) route() (string, string) {
	return match g.family {
		'api-gateway' {
			'upstream-route', 'Attach authentication to each matched route and deny unregistered operations.'
		}
		'managed' {
			'managed-integration', 'Bind each declared operation to a versioned integration and validate its authorizer before promotion.'
		}
		'service-mesh' {
			'mesh-policy', 'Bind the destination to its workload identity and restrict service traffic to declared operations.'
		}
		'reverse-proxy' {
			'proxy-upstream', 'Forward only allowed operations to the service upstream and remove untrusted identity headers.'
		}
		'none' {
			'direct', 'Keep the listener private and enforce identity and operation checks in the service.'
		}
		else {
			'custom-adapter', 'Map the allowlist through a reviewed gateway adapter and test a rejected operation.'
		}
	}
}

fn (g GatewayPlan) wire() (string, string) {
	plain, protected, binding := match g.protocol {
		'http' {
			'HTTP', 'HTTPS', 'Resolve operation IDs against the contract before binding methods and paths.'
		}
		'graphql' {
			'GraphQL over HTTP', 'GraphQL over HTTPS', 'Enforce field access in resolvers and verify the subscription transport separately.'
		}
		'grpc' {
			'HTTP/2', 'HTTP/2 with TLS', 'Preserve stream direction, trailers and deadlines through every hop.'
		}
		'event' {
			'Broker', 'Broker with TLS', 'Use a broker-native binding or a reviewed bridge and restrict publish and consume rights separately.'
		}
		'soap' {
			'SOAP over HTTP', 'SOAP over HTTPS', 'Resolve the WSDL binding and route by the declared port and action.'
		}
		else {
			'WS', 'WSS', 'Preserve the upgrade handshake and authorize each subscribed channel.'
		}
	}
	if g.tls { return protected, binding }
	return plain, binding
}

fn (g GatewayPlan) result() json2.Any {
	route, config := g.route()
	wire, binding := g.wire()
	return {
		'schema':        json2.Any('hashish.delivery-gateway/v1')
		'type':          g.kind
		'family':        g.family
		'public':        g.exposed
		'tls':           g.tls
		'protocol':      g.protocol
		'transport':     wire
		'routeKind':     route
		'service':       g.service
		'configuration': config + ' ' + binding
		'routes':        g.routes.rows('method')
	}
}
