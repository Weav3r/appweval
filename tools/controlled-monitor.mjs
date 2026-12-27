// Explicit desktop launch only. The HTTP client supplies no paths, suite,
// environment, argv or process ID. Each retry rechecks the original plan.
import { execFile, execFileSync, spawn } from 'node:child_process';
import { appendFileSync, mkdtempSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { isAbsolute } from 'node:path';
import { monitor, tailnetAddress } from '../.dart_tool/appwlocal-monitor/monitor.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const cli = root + '.dart_tool/appweval';
const [peer, tree, config, suite, expectation, ...extra] = process.argv.slice(2);
const remote = peer !== '127.0.0.1';
if (!peer || (remote && !tailnetAddress(peer)) || !tree || !isAbsolute(tree) || !config ||
    !(config === '-' || isAbsolute(config)) || !suite || !/^[a-zA-Z0-9_-]+$/.test(suite) || extra.length ||
    (expectation !== undefined && !/^EXPECTED_[A-Z_]{1,40}=[0-9]$/.test(expectation))) {
  console.error('Expected CONTROLLER_IP /WORKTREE /CONFIG.yaml|- SUITE [EXPECTED_NAME=0]');
  process.exit(2);
}
const target = ['--worktree', tree, ...(config === '-' ? [] : ['--config', config]), '--profile', 'offline'];
const selection = [...target, '--suite', suite, ...(expectation ? ['--dart-define', expectation] : [])];
const options = { cwd: root, timeout: 10000, maxBuffer: 256 * 1024 };
let plan;
try {
  if (remote) process.env.APPWLOCAL_MONITOR_IP = execFileSync('/usr/bin/tailscale', ['ip', '-4'], options).toString().trim();
  plan = JSON.parse(execFileSync(cli, ['plan', ...selection], { ...options, stdio: ['ignore','pipe','ignore'] }));
  if (plan.outcome !== 'passed' || !/^[0-9a-f]{64}$/.test(plan.planId) || plan.plan.length !== 1) throw new Error();
} catch {
  console.error('Blocked: check Tailscale, the selected offline plan and trusted CLI version.');
  process.exit(2);
}
const audit = mkdtempSync(root + '.dart_tool/control-') + '/audit.jsonl';
console.log(`Private audit: ${audit}`);
let current, closing = false, retries = 0;
const notice = () => current?.notice;
function record(action, id, parent) {
  appendFileSync(audit, JSON.stringify({ time: new Date().toISOString(), action, id, parent, plan: plan.planId }) + '\n', { mode: 0o600 });
}
function available() {
  if (closing || !current?.id || current.cancelled) return;
  if (current.child && current.child.exitCode === null && !current.child.signalCode) return { id: current.id, action: 'cancel' };
  if (current.retryable && retries < 3) return { id: current.id, action: 'retry' };
}
function request(id, action) {
  const offered = available();
  if (!offered || id !== offered.id || action !== offered.action) return false;
  record(action, id);
  if (action === 'cancel') {
    current.cancelled = true;
    return current.child.kill('SIGTERM');
  }
  retries++;
  clearInterval(current.timer);
  launch(id);
  return true;
}
const { server, update } = await monitor(remote ? 4174 : 0, remote, { peer, available, request, notice });
function launch(parent) {
  const run = current = { parent, notice: 'starting' };
  const child = run.child = spawn(cli, ['verify', ...selection, '--require-plan', plan.planId], {
    cwd: root, stdio: ['ignore', 'ignore', 'pipe'],
  });
  let reading = false;
  function refresh() {
    if (!run.id || reading || closing || current !== run) return;
    if (run.final) return update(run.final);
    reading = true;
    const finished = !run.child;
    execFile(cli, ['inspect', ...target, '--run', run.id, '--summary'], options, (error, stdout) => {
      reading = false;
      if (closing || run !== current) return;
      try {
        const report = JSON.parse(stdout);
        if (report.id !== run.id) throw new Error();
        update(report);
        run.notice = undefined;
        if (finished && !run.final) {
          record(report.outcome, run.id, parent);
          run.final = report;
          run.retryable = run.code === 1 && error?.code === 1 && report.outcome === 'failed' && report.cleanup === 'sandbox exited';
        }
      } catch {
        if (finished) {
          clearInterval(timer);
          run.notice = 'unavailable';
          console.error('Final evidence unavailable; controls disabled.');
        }
      }
      if (!finished && !run.child) refresh();
    });
  }
  const timer = setInterval(refresh, 2000);
  createInterface({ input: child.stderr }).on('line', line => {
    const match = /^APPWEVAL_RUN:(\d{16}-[a-f0-9]{12})$/.exec(line);
    if (!match || run.id) return;
    run.id = match[1];
    record('started', run.id, parent);
    refresh();
  });
  child.on('error', () => console.error('Could not launch verification.'));
  child.on('close', code => {
    run.child = null;
    run.code = code;
    if (!run.id) {
      clearInterval(timer);
      run.notice = 'blocked';
      record('blocked', undefined, parent);
      console.error('Verification did not start. Review the plan and relaunch locally.');
    } else refresh();
  });
  run.timer = timer;
}
function stop() {
  closing = true;
  server.close();
  server.closeAllConnections();
  clearInterval(current?.timer);
  current?.child?.kill('SIGTERM');
}
process.on('SIGINT', stop);
process.on('SIGTERM', stop);
launch();
