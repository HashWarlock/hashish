module main

import sdk.extension

struct Source {
	product_id string @[json: 'productId'; required]
}

struct Record {
	product_id string @[json: 'productId']
	system     string
	record_id  string @[json: 'recordId']
	outcome    string
	fields     map[string]string
}

struct Feed {
	records []Record
}

// This fixture models a stale service directory. The harness performs
// reconciliation and determines who should receive any suggested update.
fn pull(source Source) !Feed {
	if source.product_id.trim_space() == '' {
		return error('Missing product ID')
	}
	return Feed{
		records: [Record{
			product_id: source.product_id
			system:     'service-directory'
			record_id:  'svc-31'
			outcome:    'Route delivery exceptions to the current owner'
			fields:     {
				'people.productOwner.id': 'retired-owner'
				'identity.name':          'Dispatch'
			}
		}]
	}
}

fn main() {
	extension.serve[Source, Feed](.connector, 'ext.feed', pull) or { exit(1) }
}
