// Opt-in transport fixture for link_socket_loopback_test.v. No application
// data, credentials or external addresses enter this single-use connection.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { createInterface } from 'node:readline';

// In relay tests the host, channel and local endpoint each have their
// own connection. Permit only these fixture subprotocols.
const protocol=process.env.HASHISH_RELAY_SOCKET_TEST;
if(protocol)assert.ok(['pi-server.host.v6','pi-server.channel.v1','fixture.local'].includes(protocol));

// Deliberately small RFC 6455 echo peer. The built-in WebSocket client
// generates masked, unfragmented binary frames for the synthetic messages.
function echo(socket) {
  let pending = Buffer.alloc(0), closing = false;
  socket.on('data', chunk => {
    pending = Buffer.concat([pending, chunk]);
    assert.ok(pending.length <= 16384);
    while (pending.length >= 2) {
      const opcode = pending[0];
      assert.ok(opcode === 0x82 || opcode === 0x88 || (protocol && opcode === 0x81));
      assert.ok(pending[1] & 128);
      const short = pending[1] & 127;
      assert.ok(short < 127);
      const header = short === 126 ? 4 : 2;
      if (pending.length < header) return;
      const length = short === 126 ? pending.readUInt16BE(2) : short;
      const end = header + 4 + length;
      if (pending.length < end) return;
      if (length > 4096) {
        closing = true;
        pending = pending.subarray(end);
        socket.write(Buffer.from([0x88,2,0x03,0xf1])); // 1009, message too big.
        continue;
      }
      const mask = pending.subarray(header, header+4);
      const data = Buffer.from(pending.subarray(header+4, end));
      for (let i = 0; i < length; i++) data[i] ^= mask[i % 4];
      const response = Buffer.concat([pending.subarray(0,header),data]);
      response[1] = short;
      pending = pending.subarray(end);
      if (opcode === 0x88) {
        socket.end(closing ? undefined : response);
        return;
      }
      socket.write(response);
    }
  });
}

async function loopback() {
  let peer;
  const route = '/' + randomUUID();
  const server = createServer((_, res) => res.writeHead(404).end());
  server.on('upgrade', (request, socket, head) => {
    if (request.url !== route || socket.remoteAddress !== '127.0.0.1') return socket.destroy();
    server.close();
    if(protocol)assert.equal(request.headers['sec-websocket-protocol'],protocol);
    peer=socket;
    assert.equal(head.length, 0);
    const accept = createHash('sha1').update(request.headers['sec-websocket-key'] +
      '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
    socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n' +
      'Connection: Upgrade\r\nSec-WebSocket-Accept: ' + accept + '\r\n' +
      (protocol?'Sec-WebSocket-Protocol: '+protocol+'\r\n':'')+'\r\n');
    echo(socket);
  });
  server.listen(0, '127.0.0.1');
  await once(server,'listening');
  const client = new WebSocket('ws://127.0.0.1:' + server.address().port + route,protocol?[protocol]:[]);
  client.binaryType = 'arraybuffer';
  const lines = createInterface({input:process.stdin});
  lines.on('line', line => {
    if (line === 'close') return client.close(1000);
    if(protocol && line.startsWith('end ')){
      const code=Number(line.slice(4));
      assert.ok([1000,1001,1008,4000].includes(code));
      peer.write(Buffer.from([0x88,2,code>>8,code&255]));
      return;
    }
    if(protocol && line.startsWith('text '))return client.send(Buffer.from(line.slice(5),'base64').toString());
    assert.ok(line.startsWith('send '));
    client.send(Buffer.from(line.slice(5),'base64'));
  });
  client.onopen = () => console.log('open');
  client.onmessage = event => {
    if(protocol && typeof event.data==='string')return console.log('text '+Buffer.from(event.data).toString('base64'));
    assert.ok(event.data instanceof ArrayBuffer);
    console.log('message ' + Buffer.from(event.data).toString('base64'));
  };
  client.onerror = () => { throw new Error('WebSocket loopback failed'); };
  client.onclose = event => {
    console.log('close ' + event.code);
    lines.close();
    process.stdin.destroy();
  };
}

if (process.platform === 'linux' && process.env.HASHISH_LINK_SOCKET_TEST === '1') {
  setTimeout(() => process.exit(1), 10000).unref();
  await loopback();
}
