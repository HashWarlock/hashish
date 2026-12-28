// Run the pinned Radius socket pairing, flow-control, access and heartbeat
// logic with recording sockets. MIT, docs/vroom/PI-LICENSE.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {source,load,fixture} from './vroom-bridge-reference.mjs';
const file=name=>source('radius/'+name+'.ts');
const socket=file('remote-socket');
const link=file('remote-link');
const access=file('reported-access');
const proto=file('remote-protocol').match(/^export const CHANNEL_SUBPROTOCOL = .*;$/m)[0];
const {socketChannel,sendable,wire,heartbeat,usersOf,admissionsOf}=await load([
  proto,'export const wire={};',
  'function WebSocket(...args){return wire.open(...args)}',
  'WebSocket.CONNECTING=0;WebSocket.OPEN=1;',
  socket.slice(socket.indexOf('export const MESSAGE_MAX_BYTES')),
  link.slice(link.indexOf('const IDLE_MS'),link.indexOf('function lost(')),
  access.slice(access.indexOf('export function usersOf')),
  'export {sendable};'
].join('\n'));
const clocks=[];
for(const heard of [0,10000,30000])for(const pinged of [0,10000,30000]){
  for(const now of [30000,39999,40000,49999,50000,59999,60000,69999,70000,89999,90000]){
    clocks.push({now,heard,pinged,action:heartbeat(now,heard,pinged)});
  }
}
const closes=[0,999,...Array.from({length:18},(_,i)=>i+1000),2999,3000,4000,4999,5000].map(code=>({code,send:sendable(code)}));
const roles=[['1','2','3'],['1','3'],['1'],[]].map(persons=>{
  const users=usersOf([{subject:'zoe',person:'3'},{subject:'amy',person:'2'},{subject:'owner',person:'1'}],persons,'owner');
  const guests=admissionsOf(persons.includes('2')?[{subject:'guest'},{subject:'guest'}]:[]);
  return {persons,users,guests};
});
async function pair(local,ticket,upgrades){
  const attempts=[],queue=[],bytes=[],sockets=[];
  let tokens=0,refusal=0,ended=0;
  wire.open=(_,protocol,options)=>{
    if(sockets.length){
      assert.equal(protocol,'pi-server.channel.v1');
      assert.deepEqual(Object.keys(options.headers),[options.headers.authorization?'authorization':'x-radius-channel-ticket']);
      attempts.push(options.headers.authorization?'bearer':'ticket');
    }
    assert.equal(options.followRedirects,false);
    const socket=Object.assign(new EventEmitter(),{readyState:0,isPaused:false,
      pause(){this.isPaused=true},resume(){this.isPaused=false},terminate(){this.readyState=3},
      send(data,binary,done){bytes.push([data.length,binary.binary]);queue.push(done)},
      close(code){this.readyState=3;this.code=code}
    });
    sockets.push(socket);
    return socket;
  };
  const ch=socketChannel({id:'id',target:{host:'fixed',port:0},head:{headers:[],path:'/chord'},headers:[],
    url:new URL('https://fixture.invalid'),ticket:ticket?'example':undefined,
    bearer:async()=>{tokens++;return 'synthetic'}},{control:m=>{refusal=m.code},ended:()=>ended++},{});
  const answer=async(socket,status)=>{
    if(status===101){socket.readyState=1;socket.emit('open')}
    else socket.emit('unexpected-response',null,{statusCode:status,resume(){}});
    await new Promise(resolve=>setImmediate(resolve));
  };
  await answer(sockets[0],local);
  for(let i=0;i<upgrades.length;i++)await answer(sockets[i+1],upgrades[i]);
  const paired=ended===0;
  const pauses=[];
  if(paired){
    const loop=sockets[0],relay=sockets.at(-1);
    for(const n of [196609,65535,1]){
      loop.emit('message',Buffer.alloc(n),true);
      pauses.push(loop.isPaused);
    }
    queue.shift()();
    pauses.push(loop.isPaused);
    relay.emit('message',Buffer.from('ok'),false);
    assert.deepEqual(bytes,[[196609,true],[65535,true],[1,true],[2,false]]);
    loop.emit('close',4000,'');
    assert.equal(relay.code,4000);
  }
  ch.close();
  assert.equal(ended,1);
  return {local,ticket,upgrades,attempts,tokens,paired,refusal,pauses};
}
const sessions=[];
for(const args of [[101,true,[101]],[101,true,[401,101]],[101,true,[403,401]],
  [101,false,[101]],[101,false,[403]],[401,true,[]],[403,true,[]],[404,true,[]]]){
  sessions.push(await pair(...args));
}
fixture('roomrelay/testdata/relay.json',{clocks,closes,roles,sessions});
console.log('Pi relay',sessions.length,'socket sessions,',clocks.length,'heartbeats,',closes.length,'close codes,',roles.length,'reports');
