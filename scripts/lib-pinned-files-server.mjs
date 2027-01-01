// Execute the pinned Chord byte response with no network. Only the reader
// and the header collection are stand-ins. This is separate from running
// Pi's integration tests against a complete Pi installation.
import assert from 'node:assert/strict';
import {evaluate,save,source,revision} from './lib-pinned-roam.mjs';

import {checkFileTransfers,pathRules} from './lib-pinned-files-transfers.mjs';

export async function checkFileServer(git,projects,ft,table) {
  const chord=revision+':packages/chord';
  assert.equal(git('rev-parse','--verify',chord).trim(),projects['packages/chord'].tree);
  const response=git('cat-file','blob',chord+'/src/node/http/response.ts');
  const start=response.indexOf('function whole(');
  assert.ok(start>0);
  const bytesAnswer=evaluate(response.slice(start),{},'bytesAnswer');
  const dl=source('plugins/files/download.ts');
  const headersOf=evaluate(dl.slice(dl.indexOf('const PAGE_CSP ='),dl.indexOf('/**\n * The answer to `request`')),
    {},'pageHeaders');
  const paths=pathRules();
  await checkFileTransfers(paths);
  const own=source('plugins/files/own.ts');
  const route=evaluate(own.slice(own.indexOf('function transferPath(')),
    paths,'transferPath');
  const cases=source('plugins/files/test/server.test.ts').split('\n')
    .flatMap((line,index)=>/^\s*it\(/.test(line)?[index+1]:[]);
  assert.equal(cases.length,46);
  const rows=[];
  async function check(name,size,header='',page=false,relay='',method='GET'){
    const headers=new Headers(page?headersOf({framer:relay||undefined}):{});
    const chunks=[];
    const answer=bytesAnswer({mime:page?'text/html':ft.typeIn(table,name)??'application/octet-stream',
      size,ranges:true,download:name,inline:page,
      read:async(offset,length)=>{chunks.push({offset,length});return new Uint8Array(length)}},
      {method,header:key=>key==='range'?header:null},headers,{},error=>{throw error});
    if(answer.body)for await(const data of answer.body)assert.ok(data.length>0);
    const path='/review/'+name;
    const address=route('/x/pi.files/'+(page?'page':'download'),'room','docs',path);
    rows.push({name,size,header,page,relay,method,address,status:answer.status,
      headers:Object.fromEntries(headers.entries()),chunks});
  }
  for(const h of ['','bytes=2-4','bytes=0-','bytes=9-45','bytes=10-','bytes=-0','bytes=-3','bytes=-15',
    'bytes=5-1','bytes=-','bytes=1-3,4-6','Bytes=1-3',' bytes=1-3 ','bytes=+1-2','bytes=0--2',
    'bytes=2-a','bytes=00-000','bytes=99999999999999999999999-','bytes=-99999999999999999999999'])
    await check('a.txt',10,h);
  for(const h of ['','bytes=-1','bytes=0-0'])await check('empty',0,h);
  for(const name of ['beep.wav','x.svg','blob.more','résumé #4 (final)!.txt',"a'雪💡.txt",'a\u202ehtm.txt'])
    await check(name,4);
  for(const relay of ['','https://relay.example:7443'])await check('page.HTML',9,'',true,relay);
  await check('page.htm',100,'bytes=2-5',true,'','HEAD');
  await check('a.txt',10,'bytes=2-4',false,'','HEAD');
  await check('big.bin',524303,'bytes=5-');
  await check('large.bin',4294967305,'bytes=4294967296-');
  save('internal/roomfiles/pi-server.json',{cases,rows});
  console.log('Pi Files server',cases.length,'integration test locations,',rows.length,'Chord byte responses');
}
