module hashish

import os
import rand

fn test_two_product_agents_deliver_a_single_receipted_reply() ! {
	root := os.join_path(os.temp_dir(), 'vroom-mail-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	deliveries := chan string{cap: 4}
	host := VroomMailHost{
		authorize: fn (q VroomMailCheck) VroomMailGrant {
			return VroomMailGrant{
				agent:true
				active:true
				approved:q.sender in ['billing','review'] && q.target in ['billing','review']
				network:'payments'
				enabled:true
				target_live:true
				target_network:'payments'
				target_private:q.target == 'billing'
				name:q.sender
			}
		}
		deliver: fn [deliveries] (message VroomMailMessage) !string {
			deliveries <- message.request
			return 'placed'
		}
	}
	owner := vroom_agent_mail(root, 'billing', 'payments', host)!
	peer := vroom_agent_mail(root, 'review', 'payments', host)!
	if _ := peer.send('billing', 'zero', 'unrequested', false) { assert false }
	assert owner.send('review', 'one', 'Check the schema', false)! == 'message'
	assert peer.send('billing', 'two', 'Schema approved', false)! == 'reply'
	assert peer.send('billing', 'two', 'Schema approved', false)! == 'reply'
	assert deliveries.len == 2
	first := <-deliveries
	second := <-deliveries
	assert first == 'a2a:billing:one'
	assert second == 'a2a:review:two'
	forget_vroom_agent_mail(root,'review')!
	if _ := owner.send('review', 'three', 'Check again', false) { assert false }
}
