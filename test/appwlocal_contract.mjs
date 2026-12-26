// Adversarial dashboard responses, without a Docker daemon or a real CLI.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {once} from 'node:events';
import {appendFile, cp, mkdtemp, readFile, rm, writeFile} from 'node:fs/promises';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {promisify} from 'node:util';

const home = await mkdtemp(join(tmpdir(), 'appweval-contract-'));
const project = join(home, 'smoke');
const fn = {
  id: 'appwlocal-smoke-example',
  path: 'hello',
  runtime: 'go-1.23',
  timeout: 15,
  status: 'stopped',
  port: null,
  invoking: false,
  prebuilt: false
};
const workspace = {
  id: '7',
  project,
  functions: [fn]
};
let scenario, posts = 0, executionId = 0;
const server = createServer(async (request, response) => {
  const url = new URL(request.url, origin);
  function reply(value, status = 200) {
    response.writeHead(status, {'content-type': 'application/json'});
    response.end(JSON.stringify(value));
  }
  if (url.pathname === '/api/state') {
    if (scenario === 'lost') return request.socket.destroy();
    if (!url.search) return reply({workspaces: [{id: '7', project}]});
    assert.equal(url.searchParams.get('workspace'), '7');
    assert.equal(url.searchParams.get('function'), fn.id);
    return reply({workspace});
  }
  if (url.pathname === '/api/execution') {
    const id = Number(url.searchParams.get('id'));
    return reply({
      execution: {id, run: 11, workspace: 7, function: fn.id,
        method: scenario === 'wrong-method' ? 'POST' : 'GET',
        trigger: scenario === 'scheduled' ? 'scheduled' : 'manual',
        path: scenario === 'wrong-path' ? '/error' : '/',
        function_sequence: scenario === 'no-sequence' ? null : id + 10,
        status: scenario === 'wrong-status' ? 500 : 200,
        duration: scenario === 'pending' ? null : 4,
        error: scenario === 'archive-error' ? 'PRIVATE' : null},
      run: {
        id: 11,
        started: 1234,
        workspace: 7,
        function: fn.id,
        status: 'running',
        ended: scenario === 'replaced' ? 1235 : null
      }
    });
  }
  assert.equal(request.method, 'POST');
  assert.equal(request.headers.origin, origin);
  assert.match(request.headers['content-type'], /^application\/json/);
  let text = '';
  for await (const chunk of request) text += chunk;
  const data = JSON.parse(text);
  assert.equal(data.workspace, '7');
  assert.equal(data.id, fn.id);
  posts++;
  if (url.pathname === '/api/start') {
    if (scenario === 'conflict') return reply({}, 409);
    fn.port = data.port;
    fn.status = scenario === 'failure' ? 'failed' : scenario === 'timeout' ? 'starting' : 'running';
    return reply({id: fn.id, status: 'starting'}, 202);
  }
  if (url.pathname === '/api/stop') {
    fn.status = 'stopped';
    return reply({}, 202);
  }
  assert.equal(url.pathname, '/api/invoke');
  if (scenario === 'transport' || scenario === 'warming') {
    if (scenario === 'warming') scenario = 'success';
    return reply({error: 'PRIVATE', executionId: ++executionId}, 502);
  }
  const requestId = data.headers?.split(': ')[1];
  if (data.headers) assert.match(data.headers, /^x-request-id: aw-[0-9a-f]{32}$/);
  reply({
    executionId: scenario === 'reused' ? 2 : ++executionId,
    status: 200,
    truncated: false,
    body: JSON.stringify({ok: scenario !== 'invalid', requestId: scenario === 'echo' ? requestId : 'PRIVATE'})
  });
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = `http://127.0.0.1:${server.address().port}`;
async function check(action, code, reason, ...extra) {
  const result =
      await promisify(execFile)(
          resolve('.dart_tool/appweval'),
          [action, '--workspace', project, '--origin', origin, '--timeout', '1', ...extra],
          {env: {HOME: home}, timeout: 6000})
          .catch(error => error);
  assert.equal(result.code ?? 0, code, result.stdout || result.message);
  assert.ok(!result.stdout.includes('PRIVATE'));
  const report = JSON.parse(result.stdout);
  assert.equal(report.liveAllowed, false);
  if (reason) assert.match(report.reason, reason);
  return report;
}
try {
  await cp('../appwlocal/examples/smoke', project, {recursive: true});
  workspace.project = home;
  await check('up', 2, /target/);
  workspace.project = project;
  fn.path = 'other';
  await check('up', 2, /identity/);
  fn.path = 'hello';
  fn.prebuilt = true;
  await check('up', 2, /freshness/);
  fn.prebuilt = false;
  fn.invoking = true;
  await check('up', 2, /busy/);
  fn.invoking = false;
  scenario = 'lost';
  await check('up', 3, /unavailable/);
  assert.equal(posts, 0);
  scenario = 'conflict';
  await check('up', 2, /busy/);
  scenario = 'failure';
  await check('up', 3, /Accepted action failed/);
  scenario = 'timeout';
  await check('up', 3, /timeout/);
  const before = posts;
  await check('down', 2, /Unconfirmed/);
  assert.equal(posts, before);
  fn.status = 'stopped';
  await check('down', 0);
  scenario = 'warming';
  const ready = await check('up', 0, '', '--device', 'test-1');
  assert.deepEqual(ready.retryProbeIds, [1]);
  assert.equal(ready.executionId, 2);
  // Simulate competing reservations from another dashboard in this home.
  const registry = join(home, '.local/state/appweval/runtime/leases.json');
  const original = await readFile(registry, 'utf8');
  const [held] = JSON.parse(original);
  fn.status = 'stopped';
  for (const resource of ['id', 'source', 'port', 'device']) {
    await writeFile(registry, JSON.stringify([{
      ...held,
      origin: 'http://127.0.0.1:1',
      id: 'other',
      source: 'other',
      port: 1,
      device: 'other',
      [resource]: held[resource]
    }]));
    await check(
        'up', 2, new RegExp('lease: ' + resource), '--port', String(held.port), '--device',
        'test-1');
  }
  await writeFile(registry, original);
  fn.status = 'running';
  scenario = 'invalid';
  assert.equal((await check('invoke', 1)).applicationPassed, false);
  scenario = 'echo';
  const linked = await check('invoke', 0, '', '--trace');
  assert.equal(linked.requestEcho, 'matched');
  assert.equal(linked.archiveLink, 'execution-id');
  assert.equal(linked.functionSequence, linked.executionId + 10);
  for (scenario of ['wrong-status', 'wrong-path', 'wrong-method', 'scheduled', 'no-sequence',
                    'pending', 'archive-error']) {
    const mismatch = await check('invoke', 2, /metadata mismatch/, '--trace');
    assert.equal(mismatch.archiveLink, undefined);
    assert.equal(mismatch.requestEcho, 'unverified');
    assert.notEqual(mismatch.requestId, linked.requestId);
  }
  scenario = 'reused';
  await check('invoke', 2, /reused/, '--trace');
  scenario = 'transport';
  const last = executionId;
  const dropped = await check('invoke', 3, /rejected/);
  assert.equal(executionId, last + 1);
  assert.equal(dropped.transportStatus, 502);
  assert.equal(dropped.executionId, executionId);
  scenario = 'replaced';
  const count = posts;
  await check('down', 2, /confirm/);
  assert.equal(posts, count);
  scenario = 'success';
  await check('down', 0);
  await appendFile(join(project, 'hello/main.go'), '\n');
  await check('up', 2, /dependencies/);
  console.log('Dashboard failure, identity, stale input, timeout and ownership checks passed');
} finally {
  server.close();
  server.closeAllConnections();
  await rm(home, {recursive: true, force: true});
}
