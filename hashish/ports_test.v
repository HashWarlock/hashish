module hashish

fn test_embedding_a_private_forward_in_an_authenticated_host() ! {
	scope := VroomPortScope{
		owner:   'sha256:' + 'a'.repeat(64)
		product: 'billing'
		room:    '00000000-0000-0000-0000-000000000001'
		machine: 'local'
	}
	table := new_vroom_ports(scope, [5173], fn [scope] (s VroomPortScope, port int) VroomPortGrant {
		assert s == scope && port == 5173
		return VroomPortGrant{true, true, true, 1, max_i64}
	})!
	defer { table.shutdown() }
	row := table.open(scope.owner, 5173, 'Billing preview')!
	assert table.list(scope.owner)![0] == row
	assert table.handle('', 'GET', row.route).status_code == 404
	assert table.close(scope.owner, row.id)!
	assert table.handle(scope.owner, 'GET', row.route).status_code == 404
}
