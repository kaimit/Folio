import {DurableObject} from 'cloudflare:workers';
import {Store} from './store.js';
import {handleAPI} from './api.js';
import {isLocal,json} from './utils.js';
import {offers} from './payments.js';

export class FolioLedger extends DurableObject {
  constructor(ctx,env) {
    super(ctx,env);
    this.store = new Store(ctx.storage);
  }
  async fetch(req) {return handleAPI(this.store,req,this.env);}
}

const downloads = {
  'Folio-macOS-arm64.zip':'application/zip',
  'Folio-1.2-guide.md':'text/markdown; charset=utf-8',
  'SHA256SUMS.txt':'text/plain; charset=utf-8'
};
export default {
  async fetch(req,env) {
    const url = new URL(req.url);
    const path = url.pathname;
    const local = isLocal(url);
    if (!local && url.origin !== env.SITE_ORIGIN) {
      if (!['HEAD','GET'].includes(req.method)) return new Response('Forbidden',{status:403});
      return Response.redirect(env.SITE_ORIGIN + path + url.search,308);
    }
    if (path === '/healthz') return json({status:'ok',app:'Folio',version:'1.2'});
    if (path === '/api/pay/return' && req.method === 'GET') {
      const no = url.searchParams.get('out_trade_no');
      const dest = /^F[a-f0-9]{30}$/.test(no) ? '/#order-' + no : '/#account';
      return new Response(null,{status:303,headers:{'Location':dest,'Cache-Control':'no-store','Referrer-Policy':'no-referrer'}});
    }
    if (path.startsWith('/api/')) {
      if (req.method === 'GET' && path === '/api/session' && !req.headers.get('cookie')?.includes('folio_session=')) {
        return json({user:null,...offers(env)});
      }
      return env.LEDGER.getByName('folio-v1').fetch(req);
    }
    if (req.method !== 'GET' && req.method !== 'HEAD')
      return new Response('Method not allowed',{status:405,headers:{Allow:'GET, HEAD'}});
    if (path === '/admin') return Response.redirect(url.origin + '/admin/',308);
    if (path.startsWith('/admin/')) {
      const asset = await env.ASSETS.fetch(req);
      const out = new Response(asset.body, asset);
      out.headers.set('X-Robots-Tag','noindex, nofollow, noarchive');
      out.headers.set('Cache-Control','private, no-store');
      return out;
    }
    if (path.startsWith('/downloads/')) {
      const file = path.slice('/downloads/'.length);
      if (!Object.hasOwn(downloads,file)) return new Response('Not found',{status:404});
      const asset = await env.ASSETS.fetch(req);
      if (asset.status === 404) return Response.redirect('https://github.com/kaimit/Folio/releases/download/v1.2/' + file,302);
      const out = new Response(asset.body,asset);
      out.headers.set('Content-Disposition','attachment; filename="' + file + '"');
      out.headers.set('Content-Type',downloads[file]);
      out.headers.set('X-Content-Type-Options','nosniff');
      return out;
    }
    return env.ASSETS.fetch(req);
  }
};
