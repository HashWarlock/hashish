module roomimages

import hashish.internal.contracts
import json2

// The direct WorkerRuntime processor receives the declared media type.
// Unlike the content hook it cannot pass through an image whose header
// disagrees with that type. Never reflect an arbitrary type in metadata.
pub fn process(bytes []u8, declared string, limits Limits) json2.Any {
	if declared !in types || contracts.image_base64(bytes.len) < 0 {
		return json2.null
	}
	result := fit(bytes, limits, declared) or { return json2.null }
	mut value := {
		'data':     json2.Any(result.data)
		'mimeType': result.mime
	}
	if result.converted_from != '' { value['convertedFrom'] = result.converted_from }
	if result.from_size != result.to_size {
		value['resized'] = json2.Any({
			'from': json2.Any({
				'width':  json2.Any(result.from_size.width)
				'height': result.from_size.height
			})
			'to':   json2.Any({
				'width':  json2.Any(result.to_size.width)
				'height': result.to_size.height
			})
		})
	}
	return value
}
