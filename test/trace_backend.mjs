// Test fixture only, in a fresh network and PID namespace. As in the
// appwlocal smoke test the dashboard and archive are real; the CLI is not.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {once} from 'node:events';
import {mkdirSync, readFileSync, readSync, openSync, closeSync, writeFileSync} from 'node:fs';
import {createServer} from 'node:http';
import {createInterface} from 'node:readline';
import {setTimeout as delay} from 'node:timers/promises';

function fixture(binary, args, input) {
  const result = spawnSync(binary, args, {input, timeout: 10000, maxBuffer: 256 * 1024,
    env: {DB_ID: 'test_db', LABELS_HMAC_SECRET: 'offline-placeholder', PHOENIX_TRACE_JOB_REQUESTS: 'true'}});
  assert.equal(result.status, 0);
  return JSON.parse(result.stdout);
}

function fakeCli() {
  const port = Number(process.argv[process.argv.indexOf('--port') + 1]);
  let used = false;
  createServer((req, res) => {
    try {
      assert(!used && req.method === 'POST' && req.url === '/enqueue');
      used = true;
      const token = req.headers['x-request-id'];
      assert.match(token, /^\d{16}-[a-f0-9]{12}\.1$/);
      const record = fixture('/enqueue', [], token);
      assert.equal(record.status, 202);
      writeFileSync('/tmp/enqueued', JSON.stringify(record), {flag: 'wx', mode: 0o600});
      res.writeHead(202, {'content-type':'application/json'});
      res.end(JSON.stringify(record.response));
    } catch {
      res.writeHead(500).end();
    }
  }).listen(port, '127.0.0.1', () => console.log(`Visit http://localhost:${port}/ to execute your function.`));
}

// Only this controller, not the Flutter test, can assert a backend link.
function checkAttempt(mode, jobId, result, observed) {
  assert(result.jobId===jobId && observed.jobId===jobId && typeof result.attemptId==='string' &&
    result.attemptId && observed.attemptId===result.attemptId);
  if (mode==='fault') {
    assert(result.status==='unconfirmed' && result.phase==='write' && result.terminal===false && observed.state==='unconfirmed');
  } else {
    assert(result.status==='succeeded' && result.persistedStatus==='SUCCEEDED' && result.terminal===true && observed.state==='completed');
  }
}

async function check(token, mode) {
  const id = 'trace-fixture';
  mkdirSync('/tmp/project/function', {recursive:true});
  writeFileSync('/tmp/project/appwrite.config.json', JSON.stringify({functions:[
    {$id:id, runtime:'node-22', path:'function', entrypoint:'main.js'}]}));
  writeFileSync('/tmp/docker', '#!/bin/sh\nexit 0\n', {mode:0o700});
  writeFileSync('/tmp/appwrite', '#!/bin/sh\nexec /usr/bin/node /backend.mjs cli "$@"\n', {mode:0o700});
  const dashboard = spawn(process.execPath, ['/dashboard/server.mjs', '/tmp/project', '0'], {
    stdio:['ignore','pipe','ignore'],env:{PATH:'/tmp:/usr/bin',HOME:'/tmp/home',APPWLOCAL_HOST:'127.0.0.1',APPWLOCAL_DATA_DIR:'/tmp/archive'}});
  const closed = once(dashboard, 'close');
  try {
    const lines = createInterface({input:dashboard.stdout});
    const [line] = await once(lines,'line',{signal:AbortSignal.timeout(8000)});
    const origin = line.match(/^Appwrite Functions Runner: (http:\/\/127\.0\.0\.1:\d+)$/)?.[1];
    assert(origin);
    async function api(path, data) {
      const response = await fetch(`${origin}/api/${path}`, {redirect:'error',signal:AbortSignal.timeout(15000),
        ...(data && {method:'POST', headers:{Origin:origin,'Content-Type':'application/json'},body:JSON.stringify(data)})});
      assert(response.ok);
      return response.json();
    }
    const {workspaces} = await api('state');
    assert.equal(workspaces.length,1);
    assert.equal(workspaces[0].project,'/tmp/project');
    const workspace=String(workspaces[0].id);
    async function wait(status) {
      for(let n=0;n<100;n++) {
        const state=await api(`state?workspace=${workspace}&function=${id}`);
        const fn=state.workspace.functions.find(f=>f.id===id);
        if(fn.status===status) return;
        assert.notEqual(fn.status,'failed');
        await delay(50);
      }
      throw new Error('Deadline');
    }
    await api('start',{workspace,id});
    await wait('running');
    const invocation = await api('invoke',{workspace,id,method:'POST',path:'/enqueue',headers:`x-request-id: ${token}`,body:'{}'});
    assert(invocation.status===202 && invocation.truncated===false);
    const executionId = invocation.executionId;
    assert(Number.isSafeInteger(executionId) && executionId>0);
    const {execution:e,run} = await api(`execution?id=${executionId}`);
    assert(e.id===executionId && e.run===run.id && run.function===id && e.function===id &&
      String(e.workspace)===workspace && String(run.workspace)===workspace && run.status==='running' &&
      e.status===202 && e.method==='POST' && e.path==='/enqueue' && e.trigger==='manual' &&
      e.function_sequence===1 && e.error===null && Number.isInteger(e.duration));
    const body=JSON.parse(invocation.body);
    const {job,audit}=JSON.parse(readFileSync('/tmp/enqueued','utf8'));
    assert(body.requestId===token && audit.requestId===token && typeof job.id==='string' && job.id &&
      job.id===body.jobId && audit.jobId===job.id);
    const {result,snapshot}=fixture('/worker',[mode],JSON.stringify(job));
    const observed=fixture('/worker',['verify'],JSON.stringify(snapshot));
    checkAttempt(mode,job.id,result,observed);
    await api('stop',{workspace,id});
    await wait('stopped');
    // No job, attempt, payload or endpoint goes back to the app.
    return `${body.requestId}:${executionId}:${e.status}:${observed.state}`;
  } finally {
    dashboard.kill('SIGTERM');
    await closed;
  }
}

if (process.argv[2]==='self-test') {
  const result={jobId:'job',attemptId:'attempt',terminal:true,status:'succeeded',persistedStatus:'SUCCEEDED'};
  const observed={jobId:'job',attemptId:'attempt',state:'completed'};
  checkAttempt('clean','job',result,observed);
  for(const patch of [{jobId:'wrong'},{attemptId:'other'},{state:'unconfirmed'}]) {
    assert.throws(()=>checkAttempt('clean','job',result,{...observed,...patch}));
  }
  assert.throws(()=>checkAttempt('clean','job',{...result,terminal:false},observed));
  assert.throws(()=>checkAttempt('fault','job',result,observed));
  console.log('PASS: mismatched job, attempt, readback, terminal flag and fault expectation refused');
} else if(process.argv[2]==='cli') {
  if(process.argv.includes('--version')) console.log('appwrite version 28.19.0');
  else fakeCli();
} else {
  try {
    const [run,mode]=process.argv.slice(2);
    assert(/^\d{16}-[a-f0-9]{12}$/.test(run) && ['fault','clean'].includes(mode));
    const fd=openSync('/tmp/request','r');
    const buffer=Buffer.alloc(64);
    const count=readSync(fd,buffer,0,buffer.length,null);
    assert.equal(buffer.subarray(0,count).toString(),`${run}.1`);
    assert.equal(readSync(fd,buffer,0,1,null),0);
    closeSync(fd);
    const receipt=await check(`${run}.1`,mode);
    writeFileSync('/tmp/reply',receipt);
    console.log(receipt);
  } catch { process.exitCode=1; }
}
