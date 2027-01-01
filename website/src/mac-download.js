import {digest,readCookie} from './utils.js';

export const macVersion='1.2';
export const macFile='Folio-macOS-arm64.zip';
const privateHeaders={
  'Cache-Control':'private, no-store',
  'Vary':'Cookie',
  'Cross-Origin-Resource-Policy':'same-origin',
  'Referrer-Policy':'no-referrer',
  'X-Content-Type-Options':'nosniff'
};

function signIn(req){
  if(req.method==='HEAD')return new Response(null,{status:401,headers:privateHeaders});
  return new Response(null,{status:303,headers:{...privateHeaders,Location:new URL('/#download',req.url).href}});
}

function initialTransfer(req,asset){
  if(req.method!=='GET'||!asset.body||asset.headers.get('content-length')==='0')return false;
  const range=req.headers.get('range');
  // Some static file servers ignore Range and reply 200 even for a resume.
  if(range&&(!/^bytes=0+-\d*$/i.test(range.trim())||/^bytes=0+-0+$/i.test(range.trim())))return false;
  return asset.status===200 || (asset.status===206 && /^bytes 0-/.test(asset.headers.get('content-range')||''));
}

// The asset binding can reply with the entire file to a range request. Slice
// only on that fallback path, leaving normal full downloads as a direct stream.
async function rangeFallback(req,asset){
  if(asset.status!==200||req.method!=='GET')return asset;
  const range=/^bytes=(\d*)-(\d*)$/i.exec(req.headers.get('range')?.trim()||'');
  if(!range||(!range[1]&&!range[2]))return asset;
  const match=req.headers.get('if-range');
  if(match && (match.startsWith('W/') || ![asset.headers.get('etag'),asset.headers.get('last-modified')].includes(match)))return asset;
  const data=await asset.arrayBuffer(),size=data.byteLength;
  const first=range[1]?Number(range[1]):Math.max(0,size-Number(range[2]));
  const last=range[1]&&range[2]?Math.min(size-1,Number(range[2])):size-1;
  if(first>last)return new Response(null,{status:416,headers:{'Content-Range':'bytes */'+size}});
  const headers=new Headers(asset.headers);
  headers.set('Content-Range','bytes '+first+'-'+last+'/'+size);
  headers.set('Content-Length',String(last-first+1));
  return new Response(new Uint8Array(data,first,last-first+1),{status:206,headers});
}

export async function macDownload(req,env,local){
  const headers=req.headers;
  if(['sec-purpose','purpose','x-moz'].some(k=>/prefetch|prerender/i.test(headers.get(k)||''))){
    return new Response(null,{status:204,headers:privateHeaders});
  }
  const session=readCookie(req,'session',local);
  const site=headers.get('sec-fetch-site'), dest=headers.get('sec-fetch-dest');
  if(!/^[\w-]{32}$/.test(session) || (site&&!['same-origin','none'].includes(site)) ||
    (dest&&!['document','empty'].includes(dest)))return signIn(req);

  // Fetch only the known object. Never forward cookies, query parameters or
  // account identifiers to asset storage. No ZIP bytes go out before approval.
  const assetHeaders=new Headers();
  for(const key of ['range','if-range'])if(headers.has(key))assetHeaders.set(key,headers.get(key));
  let asset;
  try {
    const file=new URL('/downloads/'+macFile,req.url);
    const [hash,result]=await Promise.all([digest(session),env.ASSETS.fetch(new Request(file,{method:req.method,headers:assetHeaders}))]);
    asset=result;
    // Resolve the reader and record the start in one call. No public logging API.
    const ok=await env.LEDGER.getByName('folio-v1').permitMacDownload(hash,initialTransfer(req,asset));
    if(!ok){
      await asset.body?.cancel();
      return signIn(req);
    }
    asset=await rangeFallback(req,asset);
    if(asset.status===416){
      const range=asset.headers.get('content-range');
      await asset.body?.cancel();
      return new Response(null,{status:416,headers:range?{...privateHeaders,'Content-Range':range}:privateHeaders});
    }
    if(![200,206].includes(asset.status))throw Error('Archive unavailable');
    const out=new Response(asset.body,asset);
    for(const [k,v] of Object.entries(privateHeaders))out.headers.set(k,v);
    out.headers.set('Accept-Ranges','bytes');
    out.headers.set('Content-Type','application/zip');
    out.headers.set('Content-Disposition','attachment; filename="'+macFile+'"');
    return out;
  } catch {
    await asset?.body?.cancel().catch(()=>{});
    return new Response(req.method==='HEAD'?null:'安装包暂时无法下载，请稍后重试。',{status:503,headers:privateHeaders});
  }
}
