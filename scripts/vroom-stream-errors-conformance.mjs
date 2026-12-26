/* Compare the standalone V adapter with Pi's classifier, called by Durable
 * generation and compaction. Read only the immutable Git object. Node 24. */
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (process.argv.length !== 4 || !['--write','--check'].includes(mode))
  throw Error('Usage: node scripts/vroom-stream-errors-conformance.mjs <pi-repository> --write|--check');
const {revision} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision, /^[0-9a-f]{40}$/);
const source = execFileSync('git', ['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':packages/ai/src/utils/retry.ts'], {encoding:'utf8'});
const marker = 'const RETRYABLE_PROVIDER_ERROR_PATTERN = buildProviderErrorPattern(';
assert.ok(source.includes(marker));
const array = source.split(marker)[1].split('\n]);')[0]+'\n]';
const js = stripTypeScriptTypes(source+'\nexport const expressions = '+array+';');
const pi = await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const positives = [
  'overloaded','server_busy','servers are currently busy','currently experiencing high demand',
  'model is at capacity','admission ceiling','rateLimit','rate_limit','too many requests',
  'Throttling error: Slow down','rate increased too quickly','serviceUnavailable',
  'Service is temporarily unavailable','Service is unavailable','service.temporarily-unavailable',
  'PROVIDER_TEMPORARILY_UNAVAILABLE','Provider is temporarily unavailable',
  'Server error','internalError','Provider returned an error','providerReturnedError',
  '"type" \t: "api_error"','"type"\ufeff:\u00a0"api_error"',
  'exceeded request buffer limit while retrying upstream','unable to forward upstream',
  'upstream request failed','upstream_stream_read_error','stream was interrupted',
  'HTTP/2 stream failed','http2 stream failed','upstream SSE stream failed',
  'NetworkError','connection_error','connection refused','connection-lost','ConnectionClosed',
  'other side closed','fetch failed','request to https://example.invalid/path failed, reason: E',
  'getaddrinfo','connection reset by peer','ENOTFOUND','EAI_AGAIN','upstream connect',
  'reset before headers','socket hang up','socket connection was closed','time out',
  'timed out','timeout','terminated','schema_enforcement_failed','websocket closed',
  'WebSocketError','Websocket connection limit reached','ended without','stream ended before message_stop',
  'stream ended before a terminal response event','http2 request did not get a response',
  'Provider finish_reason: error','Provider stopped with: error','Provider stopped with: MALFORMED_RESPONSE',
  'returned an empty response','stopped before completing the response','stream disconnected before completion',
  'cut short after the reply had begun','ended the response before it was complete',
  'connection to the provider was reset','reported a failure while generating the response',
  'pending stream has been canceled','retry delay','you can retry your request',
  'try your request again','please retry your request','repeat the request later','ResourceExhausted',
  'subscription_sharing_usage_unavailable','subscription_sharing_user_unavailable',
  ...[429,500,502,503,504,520,524,525].map(code=>'http_'+code+'_gateway'),
  ...['ECONNRESET','ECONNABORTED','ECONNREFUSED','ETIMEDOUT','EPIPE'].map(code=>'Socket: '+code+'!'),
  'badEPIPE (EPIPE)','x429 +429','rate—limit','provider.is:temporarily.unavailable',
];
const messages = [...positives, ...positives.map(text=>text+' billing'), '',
  'access denied','bad API key','invalid request','prefix throttling error:','a429','429b',
  'bad_500x','1520','5020','HTTP 501','529','_EPIPE','EPIPE_','ECONNRESET2','xETIMEDOUT',
  'rate🌐limit','rate\rlimit','rate\nlimit','rate\u2028limit','rate\u2029limit','rate  limit',
  'network\nerror','request to  failed, reason:','request to x y failed, reason:',
  'request to x\u00a0y failed, reason:','"type":"api_errors"','"type":','type: api_error',
  'quota exceeded, try your request again','server_busy "code" : "1308"',
  'subscription_sharing_usage_limit_exceeded: HTTP 429', 'overloaded, insufficient_quota'];
const cases = messages.map(message=>({message,
  retry:pi.isRetryableAssistantError({stopReason:'error',errorMessage:message})}));
assert.ok(cases.slice(0, positives.length).every(row=>row.retry));
assert.ok(cases.slice(positives.length).every(row=>!row.retry));
for (const pattern of pi.expressions) {
  const expression = new RegExp(pattern,'i');
  assert.ok(positives.some(message=>expression.test(message)), 'Missing case for '+pattern);
}
const target = new URL('../sdk/extension/testdata/pi-stream-errors.json', import.meta.url);
const fixture = JSON.stringify({revision,expressions:pi.expressions.length,cases},null,2)+'\n';
if (mode === '--write') writeFileSync(target,fixture);
else assert.equal(readFileSync(target,'utf8'),fixture,'Stream error oracle changed');
console.log('Stream diagnostics', pi.expressions.length,'expressions,',cases.length,
  'messages,',positives.length,'transient',mode);
