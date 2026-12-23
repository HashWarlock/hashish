module delivery

import hashish.internal.model { str_field }
import json2

// Stacks are open-ended. These recipes are suggestions for implementing
// and testing the binding, never commands or inferred installed packages.
struct Recipe {
	adapter     string
	integration string
	test        string
}

fn recipe(stack string) Recipe {
	return match stack {
		'v', 'vlang' {
			Recipe{'V interface', 'Decode into typed structs and inject a store interface into each handler.', 'Use V table tests with a fake store to cover decoding errors and failed writes.'}
		}
		'node', 'nodejs', 'node-js', 'typescript', 'javascript', 'deno', 'bun' {
			Recipe{'JavaScript async handler', 'Validate each payload before awaiting an injected asynchronous service.', 'Use the runtime test runner to check rejected promises, timeout handling and response serialization.'}
		}
		'java', 'spring', 'spring-boot', 'jvm' {
			Recipe{'Java service interface', 'Map contract types to immutable request objects and inject the repository into a service.', 'Exercise the service with JUnit parameterized cases and verify transaction rollback on errors.'}
		}
		'dotnet', 'aspnet', 'asp-net', 'csharp' {
			Recipe{'.NET scoped service', 'Bind typed records through a scoped handler and propagate cancellation to the repository.', 'Use xUnit fixtures to verify cancellation, validation errors and the serialized response.'}
		}
		'python', 'django', 'fastapi', 'flask' {
			Recipe{'Python callable', 'Validate input models at the transport boundary and inject repository callables.', 'Use pytest fixtures for valid and malformed payloads, dependency failures and cleanup.'}
		}
		'rust' {
			Recipe{'Rust trait', 'Convert transport types with TryFrom and return typed Result errors from a repository trait.', 'Exercise conversion failures and repository errors with Rust unit tests and a mock trait implementation.'}
		}
		'go', 'golang' {
			Recipe{'Go interface', 'Pass request context through typed handlers to a narrow repository interface.', 'Use Go table tests with a fake repository to exercise canceled contexts and invalid payloads.'}
		}
		'kotlin', 'ktor' {
			Recipe{'Kotlin suspend function', 'Map data classes to a coroutine-aware service and propagate cancellation.', 'Use coroutine test dispatchers to check timeouts, cancellation and invalid model decoding.'}
		}
		'ruby', 'rails' {
			Recipe{'Ruby service object', 'Allow only declared attributes before handing a request to a service object.', 'Use RSpec examples for unauthorized attributes, error serialization and persistence rollback.'}
		}
		'php', 'laravel', 'symfony' {
			Recipe{'PHP invokable handler', 'Bind validated request objects to typed handlers through a repository interface.', 'Use PHPUnit data providers to verify invalid payloads, exceptions and response fields.'}
		}
		else {
			Recipe{'Contract adapter', 'Map each declared payload to a typed handler behind a replaceable storage boundary.', 'Run table-driven contract tests with valid, malformed and unauthorized fixtures in the native test framework.'}
		}
	}
}

fn storage_plan(store string) string {
	return match store {
		'postgres', 'postgresql', 'sql', 'sqlite', 'mysql', 'mariadb', 'sqlserver', 'sql-server',
		'oracle' {
			'Use parameterized statements and verify rollback of multi-step writes.'
		}
		'mongodb', 'mongo', 'couchdb', 'dynamodb' {
			'Validate document shape and handle concurrent updates with conditional writes.'
		}
		'neo4j', 'graph' {
			'Bind graph parameters and enforce relationship scope within a transaction.'
		}
		'kafka', 'pulsar', 'rabbitmq' {
			'Coordinate acknowledgements with durable writes and test replay after interruption.'
		}
		'redis', 'memcached' { 'Namespace keys by tenant and test expiration and cache misses.' }
		'none', 'stateless' { 'Keep request state local and verify independent retries.' }
		else { 'Isolate storage behind an adapter and test consistency and retry behavior.' }
	}
}

fn handler(protocol string, method string) string {
	if method == 'from-contract' { return 'contract-dispatch' }
	return match protocol {
		'http' {
			if method in ['GET', 'HEAD', 'OPTIONS'] { 'read-handler' } else { 'command-handler' }
		}
		'graphql' { method.to_lower_ascii() + '-resolver' }
		'grpc' { 'rpc-service' }
		'event' {
			if method in ['PUBLISH', 'SEND'] { 'publisher' } else { 'consumer' }
		}
		'soap' { 'port-handler' }
		else { 'socket-' + method.to_lower_ascii() }
	}
}

struct BackendPlan {
	kind     string
	store    string
	stack    string
	recipe   Recipe
	bindings Groups
}

fn backend_plan(stack string, data map[string]json2.Any, api ApiPlan) BackendPlan {
	mut bindings := Groups{}
	for op in api.operations { bindings.entries[handler(api.protocol, op.method)] << op.index }
	return BackendPlan{str_field(data, 'type'), str_field(data, 'store'), stack, recipe(stack), bindings}
}

fn (b BackendPlan) result() json2.Any {
	return {
		'schema':      json2.Any('hashish.delivery-backend/v1')
		'type':        b.kind
		'store':       b.store
		'stack':       b.stack
		'adapter':     b.recipe.adapter
		'integration': b.recipe.integration
		'storage':     storage_plan(b.store)
		'bindings':    b.bindings.rows('handler')
	}
}
