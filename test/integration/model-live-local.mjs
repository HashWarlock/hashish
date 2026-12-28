// Exercise the bundled SSE adapter with an ephemeral loopback endpoint.
// Each event waits for an independent authenticated room read.
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';

export async function exerciseLocalStream(exe,model,drive) {
  const status=Promise.withResolvers(),text=Promise.withResolvers();
  let requests=0,failure;
  const server=createServer(async(req,res)=>{
    try {
      assert.equal(++requests,1);
      assert.equal(req.method,'POST');
      assert.equal(req.url,'/v1/chat/completions');
      let body='';
      for await(const chunk of req)body+=chunk;
      const input=JSON.parse(body);
      assert.equal(input.model,model);
      assert.equal(input.stream,true);
      assert.equal(input.reasoning_effort,'high');
      res.writeHead(200,{'content-type':'text/event-stream'});
      const event=data=>'data: '+JSON.stringify({model,...data})+'\n\n';
      const part=(delta,finish_reason=null)=>event({choices:[{index:0,delta,finish_reason}]});
      res.write(part({role:'assistant',reasoning_content:'private-stream-fixture'}));
      await status.promise;
      res.write(part({content:'Reviewed'}));
      await text.promise;
      res.end(part({content:' release.'})+part({},'stop')+
        event({choices:[],usage:{prompt_tokens:15,completion_tokens:4}})+'data: [DONE]\n\n');
    } catch(err) {
      failure=err;
      res.destroy();
    }
  });
  server.listen(0,'127.0.0.1');
  try {
    await once(server,'listening');
    await promisify(execFile)('.tools/v/v',['-cc','gcc','-cflags','-pipe',
      '-d','local_model_choices','-d','local_model_thinking','-d','local_model_finish',
      '-d','local_model_stream','-d','local_model_port='+server.address().port,
      '-o',exe,'examples/extensions/local-model'],{timeout:180000});
    await drive(stage=>(stage==='seen-status'?status:text).resolve());
    if(failure)throw failure;
    assert.equal(requests,1);
    console.log('Verified bundled local worker over SSE, two authenticated checkpoints and one HTTP request');
  } finally {
    status.resolve();
    text.resolve();
    server.close();
    server.closeAllConnections();
  }
}
