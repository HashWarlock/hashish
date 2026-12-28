module engine

import hashish.internal.contracts
import hashish.internal.model { field, sha, str_field, valid_uuid }
import hashish.internal.roomfs
import hashish.internal.schema { schema_integer }
import json2

// A drop is an explicit, create-only use of the product's existing write
// skill. The host supplies the scope. Neither the client nor a model can
// set the privileged flag by adding a field to a normal tool request.
fn (h Harness) upload_file(host Host, op Operation, skills map[string]string) !json2.Any {
	if host.user == '' || str_field(op.request, 'tool') != 'vroom.upload' {
		return error('Vroom upload denied')
	}
	h.require_attachment_access(host, skills, true)!
	write := skills['vroom.write'] or { return error('Vroom upload denied') }
	args := field(op.request, 'args').as_map()
	path := str_field(args, 'path')
	content := str_field(args, 'content')
	id := str_field(args, 'id')
	request := str_field(args, 'requestId')
	base, outside := schema_integer(field(args, 'revision'))
	if !contracts.prompt_upload_request(args.len, base, outside, content.len,
		valid_uuid(id) && valid_uuid(request) && roomfs.valid_path(path)) {
		return error('Invalid Vroom upload')
	}
	mut params := args.clone()
	params['action'] = 'put_file'
	receipt := h.invoke(Host{...host, prompt_upload: true}, write, params)!.as_map()
	h.check_attachment_scope(host, true, true)!
	product := h.broker.product_id
	saved := field(receipt, 'revision').int()
	if !contracts.prompt_upload_receipt(int(base), saved, str_field(receipt, 'id') == id
		&& str_field(receipt, 'product') == product, str_field(receipt, 'requestId') == request,
		str_field(receipt, 'action') == 'put_file') {
		return error('Invalid Vroom upload receipt')
	}
	return {
		'product':   json2.Any(product)
		'id':        id
		'requestId': request
		'path':      path
		'digest':    sha(content)
		'revision':  saved
	}
}
