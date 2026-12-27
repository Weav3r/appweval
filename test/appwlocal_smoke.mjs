// Real disposable dashboard, synthetic CLI by default. Docker requires --docker.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {copyFile, mkdir, mkdtemp, readFile, realpath, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {dirname, join, resolve} from 'node:path';
import {createInterface} from 'node:readline';

const follow = process.argv.includes('--follow');
const docker = process.argv.includes('--docker');
const board = process.argv.includes('--board');
const consumer = process.argv.includes('--consumer');
if (consumer) assert.ok(!board && !docker, 'Consumer contract requires simulated CLI');
const visibility = process.argv.includes('--todo-read');
if (visibility) assert.ok(board && docker, '--todo-read requires --board --docker');
const runner = await realpath('../appwlocal');
const cli = resolve('.dart_tool/appweval');
const id = `appweval-${randomBytes(8).toString('hex')}`;
const dir = await mkdtemp(join(tmpdir(), 'appweval-smoke-'));
const project = join(dir, 'project');
const env = {
  PATH: `${dirname(process.execPath)}:/usr/bin:/bin`,
  HOME: dir,
  APPWLOCAL_HOST: '127.0.0.1',
  APPWLOCAL_DATA_DIR: join(dir, 'archive'),
  DOCKER_HOST: 'unix:///var/run/docker.sock',
  NO_COLOR: '1'
};
const containers = () => {
  const result = spawnSync(
      'docker', ['ps', '-a', '--filter', `name=^/${id}$`, '--format', '{{.Names}}'],
      {env, encoding: 'utf8', timeout: 10000});
  assert.equal(result.status, 0, 'Local Docker unavailable');
  return result.stdout.trim();
};
// Pause only in explicit follow mode. Never leave a dashboard behind if the
// terminal disconnects or the operator doesn't return.
async function pause(message, {review = false} = {}) {
  if (!follow) return;
  console.log(`${message} Press Enter within 120 seconds.`);
  const input = createInterface({input: process.stdin, terminal: false});
  const timer = setTimeout(() => input.close(), 120000);
  try {
    const entered = await new Promise(resolve => {
      input.once('line', () => resolve(true));
      input.once('close', () => resolve(false));
    });
    if (!entered && !review) throw new Error('Cancelled before starting the function');
    if (!entered) console.log('Review ended; verifying shutdown.');
  } finally {
    clearTimeout(timer);
    input.close();
    process.stdin.pause();
  }
}

// Inspect only non-secret fields of the per-run container, never its environment.
function todoContainer(port) {
  const format = '{{.Id}} {{.Image}} {{.State.Running}} {{json .NetworkSettings.Ports}}';
  const result = spawnSync('docker', ['container', 'inspect', '--format', format, id],
      {env, encoding: 'utf8', timeout: 10000});
  assert.equal(result.status, 0, 'Could not confirm Todo container');
  const [container, image, running, ...ports] = result.stdout.trim().split(' ');
  assert.match(container, /^[a-f0-9]{64}$/);
  assert.equal(image, 'sha256:4702df37a82c41cc17307037c3957f0bc406bd3820c1a5eb0ca812978b6848e3');
  assert.equal(running, 'true');
  const bindings = Object.values(JSON.parse(ports.join(' '))).filter(Boolean).flat();
  assert.deepEqual(bindings, [{HostIp: '127.0.0.1', HostPort: String(port)}]);
  return container;
}

// Simulate the CLI handshake only. Exercise the actual dashboard, archive,
// readiness polling, invocation transport, and shutdown across CLI processes.
async function installFixture() {
  env.PATH = `${dir}:${dirname(process.execPath)}:/usr/bin`;
  await writeFile(join(dir, 'docker'), '#!/bin/sh\nexit 0\n', {mode: 0o700});
  await writeFile(
      join(dir, 'appwrite'), `#!/usr/bin/env node
const http = require('node:http');
if(process.argv.includes('--version')) { console.log('appwrite version 28.19.0'); process.exit(0); }
const port = Number(process.argv[process.argv.indexOf('--port')+1]);
http.createServer(async (req,res) => {
  if(req.url==='/health') return res.end('ok');
  if(req.url==='/check') {
    let body=''; for await(const chunk of req) body+=chunk;
    if(req.method!=='POST'||JSON.parse(body).title!=='Review') res.statusCode=400;
    return res.end(JSON.stringify({synthetic:true,clean:true,receipts:1}));
  }
  if(req.url==='/error') res.statusCode=500;
  res.end(req.url.startsWith('/large')?'x'.repeat(131072):JSON.stringify({ok:true,requestId:req.headers['x-request-id']}));
}).listen(port,'127.0.0.1',()=>console.log('Visit http://localhost:'+port+'/ to execute your function.'));
`,
      {mode: 0o700});
}
let server, closed;
try {
  if (docker) {
    assert.equal(containers(), '');
    // Restrict filesystem inputs to the disposable home, tools and local socket.
    // CLI readiness probes use host loopback. This does not isolate networking.
    env.PATH = `${dir}:${env.PATH}`;
    env.NODE_ROOT = dirname(dirname(process.execPath));
    env.SMOKE_CLI = join(dirname(process.execPath), 'appwrite');
    await writeFile(join(dir, 'appwrite'), `#!/bin/sh
exec /usr/bin/bwrap --die-with-parent --ro-bind /usr /usr \\
  --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib /lib64 \\
  --ro-bind "$NODE_ROOT" "$NODE_ROOT" \\
  --proc /proc --dev /dev --tmpfs /tmp --bind "$HOME" "$HOME" \\
  --bind /run/docker.sock /run/docker.sock --symlink /run /var/run \\
  --chdir "$PWD" -- "$SMOKE_CLI" "$@"
`, {mode: 0o700});
  } else {
    await installFixture();
  }
  const source = join(runner, 'examples/smoke');
  const config = JSON.parse(await readFile(join(source, 'appwrite.config.json'), 'utf8'));
  config.functions[0].$id = id;
  if (board) {
    Object.assign(
        config.functions[0],
        {name: 'Board', runtime: 'dart-3.11', path: 'backend', entrypoint: 'lib/main.dart'});
    await mkdir(join(project, 'backend/lib'), {recursive: true});
    const files = ['lib/main.dart', 'lib/tasks.dart', 'lib/worker.dart', 'pubspec.yaml', 'pubspec.lock'];
    if (visibility) {
      config.functions[0].entrypoint = 'lib/read_probe.dart';
      files.push('lib/read_probe.dart', 'lib/visibility.dart');
    }
    for (const file of files) {
      await copyFile(join('examples/task_board/backend', file), join(project, 'backend', file));
    }
  } else {
    await mkdir(join(project, 'hello'), {recursive: true});
    for (const file of ['main.go', 'go.mod'])
      await copyFile(join(source, 'hello', file), join(project, 'hello', file));
  }
  if (consumer) {
    Object.assign(config.functions[0], {$id: 'reports', name: 'Reports', path: './services/reports', runtime: 'dart-3.5', entrypoint: 'lib/index.dart'});
    config.functions.push({$id: 'unused', runtime:'go-1.23', path:'hello', entrypoint:'main.go'});
    await mkdir(join(project,'services/reports/lib'),{recursive:true});
    await writeFile(join(project,'services/reports/lib/index.dart'), 'void main() {}');
  }
  await writeFile(join(project, 'appwrite.config.json'), JSON.stringify(config));
  server = spawn(
      process.execPath, [join(runner, 'server.mjs'), project, '0'],
      {cwd: dir, env, stdio: ['ignore', 'pipe', 'ignore']});
  closed = once(server, 'close');
  const lines = createInterface({input: server.stdout});
  const [first] = await once(lines, 'line', {signal: AbortSignal.timeout(10000)});
  const origin = first.match(/^Appwrite Functions Runner: (http:\/\/127\.0\.0\.1:\d+)$/)?.[1];
  assert.ok(origin, 'Missing private runner origin');
  console.log(`Temporary appwlocal dashboard: ${origin}`);
  await pause('Ready to start.');
  async function check(command, expected, ...extra) {
    const child = spawn(
        cli, [command, '--workspace', project, '--origin', origin, '--json',
          ...(consumer ? ['--function','reports', ...(command === 'down' ? [] : ['--path','/summary'])] : []), ...extra],
        {env, cwd: dir, stdio: ['ignore', 'pipe', 'inherit'], timeout: 125000});
    let text = '';
    child.stdout.on('data', chunk => {
      text += chunk;
    });
    const [code] = await once(child, 'close');
    const result = JSON.parse(text);
    console.log(
        command, result.outcome, result.status, result.functionStatus, result.executionId,
        result.reason ?? '');
    assert.equal(code, expected);
    return result;
  }
  const initial = await check('status', 0);
  assert.equal(initial.ownership, 'none');
  const approval = consumer ? ['--approve-source', initial.fingerprint] : [];
  if (consumer) {
    await check('up', 2);
    const manifest = join(project,'appwrite.config.json');
    await writeFile(manifest, JSON.stringify({...config,projectId:'unapproved'}));
    await check('up',2,...approval);
    await writeFile(manifest, JSON.stringify(config));
    const file = join(project,'services/reports/lib/index.dart');
    await writeFile(file, 'void main() { /* changed */ }');
    await check('up',2,...approval);
    await writeFile(file, 'void main() {}');
    const envFile = join(project,'services/reports/.env');
    await writeFile(envFile,'PRIVATE');
    await check('up',2,...approval);
    await rm(envFile);
  }
  const up = await check('up', 0,...approval);
  assert.equal(up.ownership, 'owned');
  const owned = board && docker ? todoContainer(up.port) : null;
  assert.equal((await check('status', 0)).runId, up.runId);
  assert.equal((await check('invoke', 0)).applicationPassed, true);
  if (visibility) {
    // Only this explicit operator test may request the two fixed public GETs.
    // appweval's synthetic CLI routes and the ordinary build never request them.
    const opts = {redirect: 'error', signal: AbortSignal.timeout(18000)};
    const response = await fetch(`${origin}/api/invoke`, {
      ...opts, method: 'POST', headers: {Origin: origin, 'Content-Type': 'application/json'},
      body: JSON.stringify({workspace: up.workspace, id, method: 'POST',
        path: '/public-visibility', body: 'check-appweval-todo'})
    });
    assert.equal(response.status, 200);
    const result = await response.json();
    console.log('public visibility', result.status, 'execution', result.executionId);
    assert.equal(result.status, 200);
    assert.equal(result.truncated, false);
    assert.ok(Number.isSafeInteger(result.executionId) && result.executionId > 0);
    const detail = await fetch(`${origin}/api/execution?id=${result.executionId}`, opts);
    assert.equal(detail.status, 200);
    const {execution, run} = await detail.json();
    assert.ok(run.id === up.runId && execution.run === up.runId && execution.function === id &&
      execution.id === result.executionId && String(execution.workspace) === up.workspace);
    assert.ok(JSON.parse(result.body).publicRowsHidden === true);
  }
  if (consumer) {
    assert.equal(up.function,'reports');
    assert.equal(up.route,'/summary');
    const otherRoute = spawnSync(cli,['invoke','--workspace',project,'--origin',origin,'--function','reports','--path','/other'],{env,cwd:dir,encoding:'utf8'});
    assert.equal(otherRoute.status,2);
    assert.match(JSON.parse(otherRoute.stdout).reason,/Stale source/);
    assert.equal((await check('invoke',0,'--trace')).requestEcho,'matched');
    await check('up',2,...approval);
  } else if (!board) {
    const failure = await check('invoke', 1, '--path', '/error', '--trace');
    assert.equal(failure.functionStatus, 500);
    assert.equal(failure.archiveLink, 'execution-id');
    assert.equal(failure.runId, up.runId);
    if (!docker) assert.equal(failure.requestEcho, 'matched');
    assert.equal(
        (await check('invoke', 3, '--path', '/large?kb=128')).reason,
        'Incomplete function response');
  }
  if (owned) {
    assert.equal(todoContainer(up.port), owned, 'Todo container changed');
    console.log('Todo image and loopback binding verified');
  }
  // A second private registry cannot adopt or stop this run.
  env.HOME = join(dir, 'observer');
  await mkdir(env.HOME);
  assert.equal((await check('status', 0)).ownership, 'borrowed');
  await check('down', 2);
  await check('invoke', 2);
  env.HOME = dir;
  await pause('Inspect executions before shutdown.', {review: true});
  assert.equal((await check('status', 0)).runId, up.runId);
  if (owned) assert.equal(todoContainer(up.port), owned, 'Todo container changed');
  if (consumer) {
    await writeFile(join(project,'services/reports/lib/index.dart'), 'void main() { /* drift */ }');
    await check('invoke',2);
  }
  assert.equal((await check('down', 0)).status, 'stopped');
  assert.equal((await check('status', 0)).ownership, 'none');
} finally {
  if (server) {
    server.kill('SIGTERM');
    await closed;
  }
  if (docker && server)
    assert.equal(containers(), '', `Check for leftover synthetic container ${id}`);
  await rm(dir, {recursive: true, force: true});
}
