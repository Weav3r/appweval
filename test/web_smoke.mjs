// Runs only inside the disposable web test namespace. No host browser/profile.
import {spawn} from 'node:child_process';
import {createServer} from 'node:http';
import {readFile} from 'node:fs/promises';
import {setTimeout as wait} from 'node:timers/promises';
import assert from 'node:assert/strict';

assert.equal(process.argv[1], '/driver.mjs');
const mode = process.argv[2];
assert(['recover', 'fail-retry'].includes(mode));
let requests = 0;
const host = '127.0.0.1';
const server = createServer(async (req,res) => {
  const path = new URL(req.url, 'http://localhost').pathname;
  res.setHeader('Cache-Control','no-store');
  if (req.method !== 'GET') return res.writeHead(405).end();
  if (path === '/check') {
    requests++;
    return res.writeHead(requests === 1 || mode === 'fail-retry' ? 503 : 204).end();
  }
  if (!/^\/[\w./-]*$/.test(path) || path.includes('..')) return res.writeHead(404).end();
  try {
    const file = path === '/' ? '/index.html' : path;
    const bytes = await readFile(`build/web${file}`);
    const mime = {html:'text/html',js:'text/javascript',wasm:'application/wasm',json:'application/json'};
    res.writeHead(200,{'Content-Type': mime[file.split('.').pop()] ?? 'application/octet-stream'}).end(bytes);
  } catch { res.writeHead(404).end(); }
});
await new Promise(resolve => server.listen(0,host,resolve));
const driver = spawn('/usr/bin/chromedriver',['--port=9515','--allowed-ips=127.0.0.1'],{stdio:'ignore'});
async function api(path, body, method = body ? 'POST' : 'GET') {
  const reply = await fetch(`http://${host}:9515/${path}`, {method,redirect:'error',
    headers:{'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(10000)});
  assert(reply.ok);
  return (await reply.json()).value;
}
async function until(predicate) {
  for(let i=0;i<150;i++) {
    if(await predicate()) return;
    await wait(100);
  }
  throw new Error('deadline');
}
let stage=21;
try {
  await until(()=>api('status').then(v=>v.ready,()=>false));
  for (const [width,height] of [[360,800],[1280,800]]) {
    stage=22;
    const {sessionId} = await api('session',{capabilities:{alwaysMatch:{browserName:'chrome',
      'goog:chromeOptions':{binary:'/usr/lib/chromium/chromium',args:['--headless','--disable-gpu','--disable-background-networking','--remote-debugging-pipe']}}}});
    const session=`session/${sessionId}`;
    const command=(cmd,params)=>api(`${session}/goog/cdp/execute`,{cmd,params});
    try {
      stage=23;
      requests=0;
      await command('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});
      await api(`${session}/url`,{url:`http://${host}:${server.address().port}/`});
      for(const [i,state] of ['start','retry','done'].entries()) {
        stage=24+i;
        await until(async()=>{
          const title=await api(`${session}/title`);
          if(title==='error') { stage=30;throw new Error(); }
          if(title.endsWith(`:${state}`) && title!==`${width}x${height}:${state}`) { stage=31;throw new Error(); }
          return title===`${width}x${height}:${state}`;
        });
        assert.equal(requests,i);
        if(state==='done') break;
        for(const type of ['mousePressed','mouseReleased']) {
          await command('Input.dispatchMouseEvent',{type,x:width/2,y:height/2,button:'left',clickCount:1});
        }
      }
    } finally {await api(session,undefined,'DELETE');}
  }
} catch { process.exitCode=stage; }
finally {driver.kill();server.close();server.closeAllConnections();}
