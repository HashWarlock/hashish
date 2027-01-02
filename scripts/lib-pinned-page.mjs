// Only the data functions are exercised. No window or navigation is installed.
import assert from 'node:assert/strict';
import {evaluate,source} from './lib-pinned-roam.mjs';

const file=source('src/api/v1/web/route.ts');
const ids=source('src/api/v1/shared/ids.ts');
const pattern=ids.match(/^export const VIEW_ID_PATTERN = (".*");$/m);
assert.ok(pattern);
const constants=file.match(/^(?:export )?const (?:VIEW_ID|PIECE|RESERVED_SEGMENTS|UNKNOWN|MALFORMED|SETTINGS|NONE|MODAL)[^\n]+/gm);
assert.equal(constants.length,8);
const part=(start,end) => {
  const i=file.indexOf(start), j=file.indexOf(end,i+1);
  assert.ok(i>0 && j>i);
  return file.slice(i,j);
};
const routeParts=[
  ...constants,
  part('export function modalRouteOf(', '/** The modal route\'s part'),
  part('export function pageOf(', 'export function navigate('),
  part('function addressParts(', '/** The field of '),
].join('\n');
export const routeSource='const VIEW_ID_PATTERN='+pattern[1]+';\n'+routeParts.replace(/^export /gm,'');
export const routes=evaluate(routeParts,
{VIEW_ID_PATTERN:JSON.parse(pattern[1])},
'({routeOf,pageOf,modalRouteOf,modalRoutePath,homePath,atPath,targetPath,VIEW_ID,RESERVED_SEGMENTS})');

export function face(value) {
  return {kind:value?.kind ?? 'none',id:value?.view ?? value?.app ?? '',from:value?.from ?? ''};
}
export function target(value) {
  return {kind:value?.kind ?? '',workspace:value?.workspace ?? '',
    id:value?.thing ?? value?.person ?? value?.group ?? ''};
}
export function unpack(value) {
  return {kind:value.kind,target:target(value.target),path:value.path ?? [],
    face:face(value.face ?? value.app),piece:value.piece ?? [],from:value.from ?? '',stray:!!value.stray};
}
export function format(value) {
  switch(value.kind) {
    case 'home': return routes.homePath(value.piece,value.app?.app);
    case 'target': return routes.targetPath(value.path,value.target,value.face,value.piece);
    case 'at': return routes.atPath(value);
    case 'unknown': return '';
    default: throw new Error('Unexpected route kind');
  }
}
