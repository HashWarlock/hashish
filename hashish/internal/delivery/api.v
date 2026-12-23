module delivery

import hashish.internal.model { str_field, string_list }
import json2

// A mapping is a reference into the declared contract. The inventory does
// not include the contract body, so never invent a path or a request type.
struct Operation {
	index    int
	method   string
	target   string
	selector string
}

struct ApiPlan {
	kind       string
	protocol   string
	contract   string
	request    string
	response   string
	operations []Operation
}

fn operation(index int, protocol string, text string) Operation {
	mut head := text.all_before(' ')
	mut target := text.all_after_first(' ').trim_space()
	if protocol == 'graphql' && !text.contains(' ') && text.contains('.') {
		head = text.all_before('.')
		target = text.all_after_first('.')
	}
	verb := head.to_upper_ascii()
	if head != text && target != '' {
		match protocol {
			'http' {
				if verb in ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD', 'OPTIONS']
					&& target.starts_with('/') && !target.contains(' ') {
					return Operation{index, verb, target, 'path'}
				}
			}
			'graphql' {
				if verb in ['QUERY', 'MUTATION', 'SUBSCRIPTION'] {
					return Operation{index, verb, target, 'root-field'}
				}
			}
			'event' {
				if verb in ['PUBLISH', 'SUBSCRIBE', 'SEND', 'RECEIVE', 'CONSUME'] {
					return Operation{index, verb, target, 'channel'}
				}
			}
			'websocket' {
				if verb in ['CONNECT', 'DISCONNECT', 'SEND', 'RECEIVE', 'SUBSCRIBE', 'PUBLISH'] {
					return Operation{index, verb, target, 'frame-or-path'}
				}
			}
			else {}
		}
	}
	return match protocol {
		'grpc' { Operation{index, 'RPC', text, 'service-method'} }
		'soap' { Operation{index, 'SOAP', text, 'port-operation'} }
		else { Operation{index, 'from-contract', text, 'operation-id'} }
	}
}

fn api_plan(api map[string]json2.Any) !ApiPlan {
	protocol := str_field(api, 'protocol')
	request, response := match protocol {
		'http' {
			'Operation parameters and request body by media type', 'Response by status and media type'
		}
		'graphql' {
			'Root field arguments and variable types', 'Selected field type, nullability and errors'
		}
		'grpc' {
			'Protobuf method input descriptor and client streaming flag', 'Output descriptor, server streaming flag and status'
		}
		'event' {
			'Channel message headers and payload', 'Declared reply or broker acknowledgement'
		}
		'soap' { 'WSDL input message parts', 'WSDL output message and fault definitions' }
		'websocket' {
			'Opening handshake and inbound frame schema', 'Outbound frame schema and close codes'
		}
		else { return error('Unsupported inventory protocol') }
	}
	mut operations := []Operation{}
	for i, text in string_list(api, 'operations') {
		operations << operation(i, protocol, text)
	}
	return ApiPlan{str_field(api, 'type'), protocol, str_field(api, 'contract'), request, response, operations}
}

fn (api ApiPlan) result() json2.Any {
	mut operations := []json2.Any{cap: api.operations.len}
	for op in api.operations {
		operations << json2.Any({
			'index':    json2.Any(op.index)
			'method':   op.method
			'target':   op.target
			'selector': op.selector
		})
	}
	return {
		'schema':         json2.Any('hashish.delivery-api/v1')
		'type':           api.kind
		'protocol':       api.protocol
		'contract':       api.contract
		'requestSchema':  api.request
		'responseSchema': api.response
		'operations':     operations
	}
}
