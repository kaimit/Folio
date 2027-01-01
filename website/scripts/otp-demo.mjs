// Loopback-only preview. No real secrets or provider traffic. No state is kept on disk.
import {readFile} from 'node:fs/promises';
import {extname} from 'node:path';
import {execFile} from 'node:child_process';
import {Response} from 'miniflare';
import {localWorker} from '../tests/otp-worker.mjs';

const mime={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.css':'text/css; charset=utf-8',
  '.svg':'image/svg+xml','.png':'image/png','.zip':'application/zip','.md':'text/plain; charset=utf-8','.txt':'text/plain'};
const noStore={'Cache-Control':'no-store','Cross-Origin-Resource-Policy':'same-origin','X-Frame-Options':'DENY'};
let latest;
function previewUI(){
  const modal=document.getElementById('account');
  const demo=document.createElement('aside');
  demo.style.cssText='margin:15px 0 0;padding:10px 14px;color:#66411f;background:#fff6e5;border-radius:12px;font:14px/1.6 system-ui';
  const info='本机演示 · 使用虚构的邮箱或手机号。不会发出真实邮件或短信。';
  demo.textContent=info;
  modal.append(demo);
  new MutationObserver(async()=>{
    demo.textContent=info;
    const input=modal.querySelector('input[autocomplete="one-time-code"]');
    if (!input) return;
    const res=await fetch('/static/preview-inbox.json',{cache:'no-store',headers:{'X-Preview':'1'}});
    if(!res.ok || !input.isConnected) return;
    const {code,channel}=await res.json();
    const fill=document.createElement('button');
    fill.type='button';
    fill.style.cssText='text-decoration:underline;font-weight:600;color:#006f67;margin-left:9px';
    fill.textContent='填入验证码';
    fill.onclick=()=>{input.value=code;input.focus();};
    demo.replaceChildren('本机模拟'+(channel==='email'?'邮件':'短信')+' · '+code,fill);
  }).observe(document.getElementById('account-content'),{childList:true});
}
const preview=await localWorker({
  onMessage:({channel,code})=>{latest={channel,code,until:Date.now()+300000};},
  async assets(req) {
    const url=new URL(req.url);
    if(url.hostname!=='127.0.0.1') return new Response(null,{status:403});
    const path=url.pathname==='/'?'/index.html':url.pathname;
    if(path==='/static/preview-inbox.json') {
      if(req.headers.get('x-preview')!=='1' || !latest || latest.until<=Date.now()) return new Response(null,{status:404});
      return Response.json(latest,{headers:noStore});
    }
    if(!/^\/(?:(?:static|assets|downloads|admin)\/)?[\w-][\w.-]*$/.test(path) || !mime[extname(path)])
      return new Response(null,{status:404});
    let data=await readFile('.site'+path).catch(()=>null);
    if(!data) return new Response(null,{status:404});
    if(path==='/index.html') {
      data=data.toString().replace('</body>','<script>('+previewUI.toString()+')()</script></body>');
    }
    return new Response(req.method==='HEAD'?null:data,{headers:{...noStore,'Content-Type':mime[extname(path)]}});
  }
});
const url=await preview.ready;
console.log('本机验证码演示（模拟邮件、短信，退出后清空数据） '+url.href+'#account');
if (process.platform==='darwin' && process.argv.includes('--open')) {
  execFile('/usr/bin/open',[url.href+'#account'],error=>{
    if(error) console.info('请在浏览器中打开上方地址。');
  });
}
for(const signal of ['SIGINT','SIGTERM']) process.once(signal,async()=>{await preview.dispose();process.exit(0);});
