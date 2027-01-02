// Run the upstream test callbacks first. Record their calls and returns for
// the V suite, including full output digests for the four long inputs.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const transcript = name => source('plugins/transcript/' + name + '.ts');
const quote = evaluate(transcript('quote-text'),{},'({messageParts,plainText})');
const display = evaluate(transcript('content'),{plainText:quote.plainText},'thoughtWords');
const declaration = source('plugins/harness/contract.ts').match(/export const ConversationKey = str<ConversationKey>\(([^;]+)\);/);
assert.ok(declaration);
const key = evaluate('const key = ' + declaration[1],{},'key');
assert.deepEqual(key,{max:20,pattern:'^[1-9][0-9]*$'});
const pattern = new RegExp(key.pattern);
const route = evaluate(transcript('steps-route'),{
  ConversationKey:key,checkValue:(schema,value) =>
    typeof value === 'string' && value.length <= schema.max && pattern.test(value) ? undefined : 'invalid',
},'stepsRoute');

const parts = [],plain = [],lines = [],routes = [],long = [],checks = [];
const stress = [['[','`a',''],['[','``a`',''],['',' _a',''],['','[','a](b']];
const messageParts = text => {
  const result = quote.messageParts(text);
  parts.push({text,result});
  return result;
};
const plainText = text => {
  const result = quote.plainText(text);
  if (text.length < 10000) plain.push({text,result});
  else {
    const [start,unit,end] = stress.find(([a,b,c]) => a + b.repeat(100000) + c === text);
    long.push({start,unit,end,digest:createHash('sha256').update(result).digest('hex')});
  }
  return result;
};
const thoughtWords = text => {
  const result = display(text);
  lines.push({text,result});
  return result;
};
const stepsRoute = {
  parse(input) {
    const parsed = route.parse(input);
    routes.push({input,valid:parsed !== undefined,spot:parsed?.value ?? {},output:route.format(parsed?.value)});
    return parsed;
  },
  format:route.format,
};
for (const [name,count] of [['quote-text',20],['content',3],['steps-route',3]]) {
  const before = checks.length;
  evaluate(transcript('test/' + name + '.test'),{
    describe:(_,fn) => fn(),it:(title,run) => {run(); checks.push(title)},
    assert,messageParts,plainText,thoughtWords,stepsRoute,ids:{conversation:n => n},
  });
  assert.equal(checks.length - before,count);
}
assert.equal(long.length,4);
for (const text of ['🚀 👩🏽‍💻\n > 🧪 @billing\n\n  check','\uFEFFheading\n\n~~~lang\n> code\n~~~~\n> quote',
  '\t> literal\r\n   >   text', '   >\n> \n > end\n# list','\u2000\n  > @x\n\n🤖 sign off',
  '>\n\n> b\n   >   ', '````\n> a\n```\n> b\n````\n> c']) messageParts(text);
for (const n of ['00','1','01','9'.repeat(20),'9'.repeat(21),'3\n','٣']) stepsRoute.parse([n,'run']);
for (const text of ['## 12) [x] > **done**','![_img_](a) [_raw_](link)','a\u00a0b\uFEFFc\u0085d',
  '`inline` [`]`](url) and __word__', '***bold***\r**next**', '~~~~\n~~~\n> example\n~~~~']) {
  plainText(text);
  thoughtWords(text);
}
// Exercise combinations missing from individual examples with a stable seed.
let seed = 77;
for (let i = 0; i < 128; i++) {
  const alphabet = ['a','x',' ',' *','_','!','[',']','(',')','`','``','_','\n','\r','~~','🧪','**','>','\t'];
  let text = '';
  for (let j = 0; j < 24; j++) {
    seed = (Math.imul(seed,1664525) + 1013904223) >>> 0;
    text += alphabet[(seed >>> 12) % alphabet.length];
  }
  plainText(text);
}
save('internal/roomtranscript/testdata/pi-text.json',{checks,parts,plain,lines,routes,long});
console.log('PASS transcript text',checks.length,'callbacks',parts.length,'messages',plain.length,'previews',
  lines.length,'display samples',routes.length,'routes',long.length,'long previews');
