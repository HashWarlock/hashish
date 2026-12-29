module main

import hashish.testing
import json2

// An offline review. Each plugin explicitly supplies its allowed tools.
// The model, product and reply are synthetic. The store uses Durable.
fn main() {
	check := testing.Tool{
		name:        'check'
		replay_safe: true
		accept:      fn (args json2.Any) bool {
			return args.as_map().len == 1 && (args.as_map()['product'] or { return false }).str() == 'billing'
		}
		execute:     fn (_ string, _ json2.Any) !json2.Any {
			return {
				'text': json2.Any('No critical findings.')
			}
		}
	}
	server := testing.test_server(testing.Options{
		plugins: [testing.test_model_provider(), testing.Plugin{ name: 'inventory', tools: [check] }]
	})!
	defer { server.close() or { panic(err) } }
	review := testing.test_harness(server, testing.HarnessOptions{
		plugins:  ['inventory']
		sections: {
			'release': 'Check Billing before launch.'
		}
	})!
	review.respond([testing.call_answer('check', {
		'product': json2.Any('billing')
	})!, 'Ready for owner review.'])!
	review.submit('billing-release', 'Is Billing ready?')!
	review.step()!
	review.step()!
	println('Billing  |  Check saved. Restarting the worker.')
	review.restart()!
	answer := review.settle('billing-release')!
	println('Review   |  ' + review.results()![0].text)
	println('Billing  |  ' + answer)
}
