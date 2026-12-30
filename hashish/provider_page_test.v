module hashish

import hashish.internal.model
import net.http

fn test_provider_page_public_entry_points() ! {
	host := vroom_sign_ins('shop', model.sha('synthetic'), fn (_ string, _ string, _ string, _ string, _ string) i64 {
		return 7
	})!
	defer { host.close() }
	returns := vroom_oauth_returns()
	defer { returns.close() }
	origin := 'http://127.0.0.1:9456'
	mut request := http.Request{ url: vroom_provider_page_path }
	request.add_header(.host, '127.0.0.1:9456')
	form := vroom_provider_page(host, VroomProviderForm{
		name:    'Shop'
		flow:    'shop.provider'
		thing:   'catalog'
		page:    origin
		methods: [VroomProviderMethod{'key', 'Key', false}]
	}, fn (action VroomProviderAction) !VroomProviderStep {
		if action.question == '' {
			return VroomProviderStep{ question: 'select', label: 'Region', choices: [VroomProviderOption{'region', 'Test'}] }
		}
		action.finish('{"synthetic":true}'.bytes())!
		return VroomProviderStep{}
	})!
	assert form.respond(request).status_code == 200
	assert form.completed() == none
	form.close()
	assert form.respond(request).status_code == 403
	page := host.radius_page(returns, origin, 'catalog', 'https://gateway.test', 'https://login.test')!
	assert page.respond(request).status_code == 200
	page.close()
}
