module main

// A read-only view of one product. Keep its board open as the host
// publishes a live session, then releases that session's last connection.
import hashish
import os

fn file_view_probe() ! {
	check(os.args.len == 4)!
	who := 'sha256:' + os.args[2]
	pin := os.args[3]
	chat := 'f16ab462-8fe2-4d35-802e-69313de04417'
	worker := '067235e7-4fda-44d4-a13f-5f18bafb00dd'
	policy := hashish.open_vroom_mcp_file_policy(os.getwd(), who, 'billing', true, file_access)!
	board := hashish.open_vroom_mcp_file_board('billing', fn [who, chat, worker] (product string, id string,
		role string, actor string) i64 {
		if product != 'billing' || id != chat { return 0 }
		if role == 'person' && actor == who { return 1 }
		if role == 'worker' && actor == worker { return 1 }
		return 0
	})!
	for _ in 0 .. 2 {
		mut probe := &FileProbe{}
		idle := board.read(chat, 'person', who)!
		check(idle.kind == 'missing')!
		file_step(idle.kind)!
		runtime := probe.connect(policy, who, pin)!
		defer { runtime.close() }
		reporter := board.attach(chat, worker, runtime)!
		defer { reporter.close() }
		check(board.read(chat, 'person', who)!.kind == 'missing' && probe.reads == 0)!
		revision := file_offer(runtime.refresh()!, 1)!
		file_call(runtime, revision)!
		reporter.report()!
		reads := probe.reads
		online := board.read(chat, 'person', who)!
		check(online.kind == 'known' && online.machine_file && online.refused == 0 && probe.reads == reads)!
		file_step(online.kind)!
		runtime.close()
		// Even an attached reporter must not keep an old status or a worker.
		stopped := board.read(chat, 'person', who)!
		check(stopped.kind == 'missing' && probe.reads == reads)!
		if _ := reporter.report() { return error('retired worker republished') }
		reporter.close()
		check(board.read(chat, 'person', who)!.kind == 'missing')!
		file_step(stopped.kind)!
	}
}
