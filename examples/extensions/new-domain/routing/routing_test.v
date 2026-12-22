module routing

fn test_route_only_urgent_tickets_to_expedite() {
	assert select_queue(true) == expedite
	assert select_queue(false) == standard
}
