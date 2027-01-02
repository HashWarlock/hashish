// Capture actual calls from Pi's file-open tests. A pane token and a
// workspace ID stand in for the page host. The subject's two string
// constraints and the path grammar come from the pinned implementation.
import assert from 'node:assert/strict';
import { evaluate, save, source } from './lib-pinned-roam.mjs';

export function checkFileOpen(paths) {
  const FilePane = 'pi.files.file', FilesPane = 'pi.files.pane';
  const { FileSubject } = evaluate(source('plugins/files/file-mention.ts'), {
    PLACED_PATH_PATTERN: paths.PLACED_PATH_PATTERN,
    obj: fields => fields, str: field => field,
    filesPlugin: { id: name => name }, defineMentionType: () => {},
  }, '({ FileSubject })');
  const { filesRoute } = evaluate(source('plugins/files/spot.ts'), paths, '({ filesRoute })');
  const api = evaluate(source('plugins/files/file-open.ts'), { ...paths, FilePane, FilesPane },
    '({ fileKey, fileOpenAt, filePath, folderScope, isPathQuery, pathLabel, pathStep, stepLabel })');
  const cases = [], rows = [];
  function record(op, args, values) {
    rows.push({ op, args: args.map(x => x ?? ''), values: values.map(String) });
  }
  const exposed = {};
  for (const op of ['isPathQuery', 'filePath', 'pathStep', 'pathLabel', 'stepLabel']) {
    exposed[op] = (...args) => {
      const out = api[op](...args);
      record(op, args, op === 'pathStep' ? [out.folder, out.prefix, out.typed] : [out]);
      return out;
    };
  }
  evaluate(source('plugins/files/test/file-open.test.ts'), {
    ...exposed, assert, FilePane, FilesPane, filesRoute, FileSubject,
    ids: { workspace: key => key }, describe: (_, run) => run(),
    it(name, run) { cases.push(name); assert.equal(run(), undefined); },
    checkValue(schema, subject) {
      assert.equal(schema, FileSubject);
      const ok = Object.entries(schema).every(([name, { min, max, pattern }]) => {
        const value = subject[name];
        return typeof value === 'string' && value.length >= min && value.length <= max
          && new RegExp(pattern).test(value);
      });
      record('subject', [subject.machine, subject.path], [ok]);
      return ok ? undefined : 'invalid';
    },
    fileOpenAt(subject, label) {
      const at = api.fileOpenAt(subject, label);
      at.show({ open(pane, target, options) {
        record('open', [subject.machine, subject.path, label],
          [pane, Boolean(options?.pending), ...filesRoute.format(target.spot ?? target)]);
      } });
      return at;
    },
    folderScope(subject, label, where) {
      const scope = api.folderScope(subject, label, where);
      record('scope', [subject.machine, subject.path, label, where.workspace],
        scope ? [scope.workspace, scope.location.machine, scope.location.folder] : []);
      return scope;
    },
    fileKey(subject) {
      const key = api.fileKey(subject);
      record('key', [subject.machine, subject.path], [key]);
      return key;
    },
  });
  assert.equal(cases.length, 16);
  assert.equal(rows.length, 99);
  console.log('Pi Files navigation', cases.length, 'tests,', rows.length, 'results');
  save('internal/roomfiles/pi-file-open.json', { cases, rows });
}
