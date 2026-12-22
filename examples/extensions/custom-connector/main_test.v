module main

import sdk.extension

fn test_feed_carries_product_id_and_stale_evidence() ! {
	body := '{"protocol":1,"kind":"connector","name":"ext.feed","input":{"productId":"demo"}}'
	reply := extension.respond[Source, Feed](body, .connector, 'ext.feed', pull)!
	assert reply.contains('"productId":"demo"')
	assert reply.contains('"people.productOwner.id":"retired-owner"')
	if _ := pull(Source{ product_id: ' ' }) {
		assert false, 'Missing product accepted'
	}
}
