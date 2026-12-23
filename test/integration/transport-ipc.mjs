// Test-only bridge for link_ipc_child_test.v. Only the control stream uses
// base64. The fork's IPC channel transports actual V8 Uint8Array messages.
import assert from 'node:assert/strict'
import { fork } from 'node:child_process'
import { createInterface } from 'node:readline'

if (process.argv[2] === 'echo') {
  process.on('disconnect', () => process.exit(1))
  process.on('message', message => {
    assert(message instanceof Uint8Array)
    if (message[0] === 0xff) process.exit(0)
    process.send(message)
  })
  process.send({ start: 'application' })
} else {
  const input = createInterface({ input: process.stdin })
  let child
  let detached = false
  let exited = false
  let sent = 0
  let pending = 0
  const queue = []
  const timeout = setTimeout(() => {
    child?.kill()
    assert.fail('IPC bridge timed out')
  }, 15_000)

  function finish() {
    if (!detached || !exited || pending) return
    assert.equal(sent, 22)
    assert.equal(queue.length, 0)
    clearTimeout(timeout)
    input.close()
    process.stdin.destroy()
    console.log('done')
  }

  function receive(message) {
    if (message instanceof Uint8Array) {
      console.log('bytes', Buffer.from(message).toString('base64'))
    } else {
      assert.deepEqual(message, { start: 'application' })
      console.log('application')
    }
  }

  function disconnected() {
    console.log('disconnected')
  }

  input.on('line', line => {
    if (line === 'attach') {
      assert.equal(child, undefined)
      child = fork(new URL(import.meta.url), ['echo'], {
        serialization: 'advanced', stdio: ['ignore', 'ignore', 'inherit', 'ipc'],
      })
      child.on('message', receive)
      child.on('disconnect', disconnected)
      child.once('exit', (code, signal) => {
        assert.equal(signal, null)
        assert.equal(code, 0)
        exited = true
        finish()
      })
    } else if (line.startsWith('send ')) {
      queue.push(new Uint8Array(Buffer.from(line.slice(5), 'base64')))
    } else if (line === 'flush') {
      // Submit the entire second burst in one turn, so splitting stdin
      // across multiple reads cannot serialize the sends with child exit.
      assert.equal(queue.length, sent === 0 ? 1 : 21)
      for (const data of queue.splice(0)) {
        const id = sent++
        pending++
        child.send(data, error => {
          pending--
          console.log(error ? 'failed' : 'sent', id)
          finish()
        })
      }
    } else if (line === 'detach') {
      assert(!detached)
      child.off('message', receive)
      child.off('disconnect', disconnected)
      assert.equal(child.listenerCount('message'), 0)
      assert.equal(child.listenerCount('disconnect'), 0)
      detached = true
      finish()
    } else {
      assert.fail(`Unexpected command: ${line}`)
    }
  })
}
