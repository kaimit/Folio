import {DurableObject} from 'cloudflare:workers';
import {Store} from './store.js';
import {handleAPI} from './api.js';
import {isLocal,json} from './utils.js';
import {offers} from './payments.js';
import {loginMethods} from './delivery.js';
import {macDownload,macFile,macVersion} from './mac-download.js';

export class FolioLedger extends DurableObject {
  constructor(ctx,env) {
    super(ctx,env);
    this.store = new Store(ctx.storage);
  }
  async fetch(req) {return handleAPI(this.store,req,this.env);}
  permitMacDownload(hash,started) {
    return this.store.permitMacDownload(hash,macVersion,started,Date.now());
  }
}

const downloads = {
  'Folio-1.2-guide.md':'text/markdown; charset=utf-8',
  'SHA256SUMS.txt':'text/plain; charset=utf-8'
};
const guestSession = env => ({user:null,loginMethods:loginMethods(env),...offers(env)});
const hasSessionCookie = req => req.headers.get('cookie')?.includes('folio_session=');

async function homepage(req,env) {
  // Only anonymous traffic gets the public sign-in options in the document.
  // Avoid reusing an older HTML variant across login, logout or configuration changes.
  const headers = new Headers(req.headers);
  headers.delete('If-None-Match');
  headers.delete('If-Modified-Since');
  const asset = await env.ASSETS.fetch(new Request(req,{headers}));
  if (asset.status !== 200 || !asset.headers.get('content-type')?.includes('text/html')) return asset;
  const out = new Response(asset.body,asset);
  out.headers.set('Cache-Control','private, no-store');
  out.headers.delete('ETag');
  out.headers.delete('Last-Modified');
  if (req.method !== 'GET' || hasSessionCookie(req)) return out;
  const config = btoa(JSON.stringify(guestSession(env)));
  return new HTMLRewriter().on('html',{
    element(el) {el.setAttribute('data-folio-guest',config);}
  }).transform(out);
}

export default {
  async fetch(req,env) {
    const url = new URL(req.url);
    const path = url.pathname;
    const local = isLocal(url);
    if (!local && url.origin !== env.SITE_ORIGIN) {
      if (!['HEAD','GET'].includes(req.method)) return new Response('Forbidden',{status:403});
      return Response.redirect(env.SITE_ORIGIN + path + url.search,308);
    }
    if (path === '/healthz') return json({status:'ok',app:'Folio',version:macVersion});
    if (path === '/api/pay/return' && req.method === 'GET') {
      const no = url.searchParams.get('out_trade_no');
      const dest = /^F[a-f0-9]{30}$/.test(no) ? '/#order-' + no : '/#account';
      return new Response(null,{status:303,headers:{'Location':dest,'Cache-Control':'no-store','Referrer-Policy':'no-referrer'}});
    }
    if (path.startsWith('/api/')) {
      if (req.method === 'GET' && path === '/api/session' && !hasSessionCookie(req)) {
        return json(guestSession(env));
      }
      return env.LEDGER.getByName('folio-v1').fetch(req);
    }
    if (req.method !== 'GET' && req.method !== 'HEAD')
      return new Response('Method not allowed',{status:405,headers:{Allow:'GET, HEAD'}});
    if (path === '/admin') return Response.redirect(url.origin + '/admin/',308);
    if (path === '/admin/' || path === '/admin/index.html') {
      const asset = await env.ASSETS.fetch(req);
      const out = new Response(asset.body, asset);
      out.headers.set('X-Robots-Tag','noindex, nofollow, noarchive');
      out.headers.set('Cache-Control','private, no-store');
      return out;
    }
    if (path.startsWith('/downloads/')) {
      const file = path.slice('/downloads/'.length);
      if (file === macFile) return macDownload(req,env,local);
      if (!Object.hasOwn(downloads,file)) return new Response('Not found',{status:404});
      const asset = await env.ASSETS.fetch(req);
      if (asset.status === 404) return new Response('文件暂时不可用。',{status:404});
      const out = new Response(asset.body,asset);
      out.headers.set('Content-Disposition','attachment; filename="' + file + '"');
      out.headers.set('Content-Type',downloads[file]);
      out.headers.set('X-Content-Type-Options','nosniff');
      return out;
    }
    // Only explicitly public paths may fall through to unchecked static serving.
    if (path==='/' || path==='/index.html') return homepage(req,env);
    if (/^\/(assets|static)\/[\w.-]+$/.test(path)) return env.ASSETS.fetch(req);
    return new Response('Not found',{status:404});
  }
};
