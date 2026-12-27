// Optional local contract: requires the restored Task board and the reviewed
// appwlocal monitor worktree. Never opens a browser or a tailnet listener.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { readFileSync } from 'node:fs';
import { setTimeout as delay } from 'node:timers/promises';
import { once } from 'node:events';

const child = spawn(process.execPath, ['tools/controlled-monitor.mjs', '127.0.0.1', process.cwd(),
  `${process.cwd()}/examples/task-board.yaml`, 'board', 'EXPECTED_RECEIPTS=2'], {
  env: { PATH: '/usr/bin', HOME: process.env.HOME }, stdio: ['ignore', 'pipe', 'ignore'],
});
const closed = once(child, 'close');
try {
  let origin, audit;
  for await (const line of createInterface({ input: child.stdout })) {
    if (line.startsWith('Private audit: ')) audit = line.slice(15);
    origin = line.match(/^Evaluation monitor: (http:\/\/127\.0\.0\.1:\d+)$/)?.[1];
    if (origin) break;
  }
  assert(origin && audit, 'controlled launcher unavailable');
  const url = `${origin}/api/evaluations`;
  async function waitFor(predicate) {
    for (let i = 0; i < 400; i++) {
      const data = await (await fetch(url)).json();
      if (predicate(data)) return data;
      await delay(250);
    }
    assert.fail('Timed out waiting for evaluation state');
  }
  async function post(id, action, headers = {}, body) {
    return (await fetch(`${url}/${id}/${action}`, { method:'POST', body,
      headers:{ Origin:origin, 'X-Appweval-Control':'1', ...headers } })).status;
  }
  const first = await waitFor(data => data.control?.action === 'retry');
  const id = first.control.id;
  assert.equal(first.runs[0].outcome, 'failed');
  assert.deepEqual(first.runs[0].checks[0].comparison, [2, 1]);
  assert.equal(await post(id,'retry',{Origin:'http://other.invalid'}),403);
  assert.equal(await post(id,'retry',{'X-Appweval-Control':'0'}),403);
  assert.equal(await post(id,'retry',{},'unexpected'),400);
  assert.equal(await post(id,'start'),400);
  assert.equal(await post(id,'cancel'),409);
  assert.equal(await post(id,'retry'),202);
  assert.equal(await post(id,'retry'),409);
  const second = await waitFor(data => data.control?.action === 'cancel');
  assert.notEqual(second.control.id,id);
  assert.equal(await post(id,'cancel'),409);
  assert.equal(await post(second.control.id,'cancel'),202);
  assert.equal(await post(second.control.id,'cancel'),409);
  const done = await waitFor(data => data.runs[0]?.outcome === 'cancelled');
  assert.equal(done.runs[0].cleanup,'sandbox exited');
  assert.equal(done.runs[1].id,id);
  assert.equal(done.control,undefined);
  const events = readFileSync(audit,'utf8').trim().split('\n').map(line=>JSON.parse(line));
  assert.deepEqual(events.map(e=>e.action), ['started','failed','retry','started','cancel','cancelled']);
  assert.equal(events[3].parent,id);
  console.log('PASS: failed expectation, owned retry, stale/duplicate refusal, cancellation, cleanup and audit');
} finally {
  child.kill();
  await closed;
}
