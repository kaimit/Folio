import assert from 'node:assert/strict';
import test from 'node:test';
import {generateKeyPairSync,randomBytes,sign} from 'node:crypto';
import {build} from 'esbuild';
import {Miniflare, Response, convertV4MiniflareOptions} from 'miniflare';
import {merchantPair} from '../scripts/merchant-keys.mjs';
import {publicPart,ticket} from '../scripts/admin-mac.mjs';
import {macFile} from '../src/mac-download.js';

const keyPair=()=>generateKeyPairSync('rsa',{modulusLength:2048,
  privateKeyEncoding:{type:'pkcs8',format:'pem'},publicKeyEncoding:{type:'spki',format:'pem'}});
const merchant = keyPair(), provider = keyPair();
const site = 'https://folio.example.test';
const owner=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey;
const keys = merchantPair(merchant.privateKey,provider.publicKey);

test('merchant key setup rejects a local public key or a private provider key',()=>{
  assert.throws(()=>merchantPair(merchant.privateKey,merchant.publicKey));
  assert.throws(()=>merchantPair(merchant.privateKey,provider.privateKey));
  assert.match(keys.privatePEM,/PRIVATE KEY/);
  assert.match(keys.publicPEM,/PUBLIC KEY/);
});

test('real Workers runtime with disposable SQLite, simulated merchants and no internet access',async t=>{
  const bundle=await build({entryPoints:['src/worker.js'],external:['cloudflare:workers'],format:'esm',platform:'browser',target:'es2022',bundle:true,write:false});
  const mf=new Miniflare(convertV4MiniflareOptions({
    cf:false, durableObjectsPersist:false, workers:[{name:'folio-test',
    modules:true, script:bundle.outputFiles[0].text, compatibilityDate:'2026-06-01',
    durableObjects:{LEDGER:{className:'FolioLedger',useSQLite:true}},
    serviceBindings:{ASSETS:req=>{
      const path=new URL(req.url).pathname;
      if(path==='/downloads/'+macFile)return new Response(req.method==='HEAD'?null:'test ZIP');
      if(path==='/downloads/SHA256SUMS.txt')return new Response('test hash');
      return new Response(null,{status:404});
    }},
    bindings:{SITE_ORIGIN:site,MONTH_CENTS:'990',YEAR_CENTS:'9900',MEMBER_NOTES:'enabled',FOLIO_ADMIN_PUBLIC_KEY:publicPart(owner),
      FOLIO_CHECKOUT:'live',PAY_CHANNELS:'alipay,wechat',
      ALIPAY_APP_ID:'fixture-app',ALIPAY_SELLER_ID:'fixture-seller',ALIPAY_PRIVATE_KEY:keys.privatePEM,ALIPAY_PUBLIC_KEY:keys.publicPEM,
      WX_APP_ID:'wx-fixture',WX_MCH_ID:'1234567890',WX_SERIAL:'01234567',WX_API_V3_KEY:randomBytes(16).toString('hex'),
      WX_PRIVATE_KEY:keys.privatePEM,WX_PLATFORM_PUBLIC_KEY:keys.publicPEM,WX_PLATFORM_KEY_ID:'PUB_KEY_ID_123'},
    outboundService:async req=>{
      if(req.url !== 'https://api.mch.weixin.qq.com/v3/pay/transactions/native')return new Response(null,{status:403});
      const data=await req.json();assert.equal(data.amount.total,9900);
      const body=JSON.stringify({code_url:'weixin://wxpay/bizpayurl?pr=no-payment'}),
        stamp=String(Math.floor(Date.now()/1000)),nonce='local';
      const signature=sign('sha256',Buffer.from(stamp+'\n'+nonce+'\n'+body+'\n'),provider.privateKey).toString('base64');
      return new Response(body,{headers:{'Wechatpay-Serial':'PUB_KEY_ID_123','Wechatpay-Signature':signature,'Wechatpay-Timestamp':stamp,'Wechatpay-Nonce':nonce}});
    }}]
  }));
  t.after(()=>mf.dispose());
  let cookie='';
  async function api(path,body) {
    const res=await mf.dispatchFetch(site+'/api/'+path,{method:body?'POST':'GET',
      headers:{origin:site,cookie,'Content-Type':'application/json','X-Folio-Request':'1'},
      body:body?JSON.stringify(body):undefined});
    if (res.headers.has('set-cookie')) cookie=res.headers.get('set-cookie').split(';')[0];
    assert.equal(res.status,200,path);
    return res.json();
  }
  const download=(options={})=>mf.dispatchFetch(site+'/downloads/'+macFile,{redirect:'manual',headers:{cookie},...options});
  const gated=await download();
  assert.equal(gated.status,303);assert.equal(gated.headers.get('Location'),site+'/#download');
  assert.equal((await mf.dispatchFetch(site+'/downloads/SHA256SUMS.txt')).status,200);
  const signedUp=await api('auth/register-code',{name:'Local fixture'});
  assert.equal((await api('session')).user.nickname,'Local fixture');
  assert.equal((await api('auth/begin',{kind:'attach'})).options.rp.id,'folio.example.test');
  cookie='';
  await api('auth/login-code',{code:signedUp.code});
  assert.equal((await download({method:'HEAD'})).status,200);
  const freeDownload=await download();
  assert.equal(freeDownload.status,200);
  assert.equal(await freeDownload.text(),'test ZIP');
  assert.equal(freeDownload.headers.get('cache-control'),'private, no-store');
  const resumed=await download({headers:{cookie,Range:'bytes=4-'}});
  assert.equal(resumed.status,206);assert.equal(await resumed.text(),' ZIP');
  const order=await api('orders',{term:'month',cents:990,channel:'alipay'});
  assert.equal(new URL(order.url).hostname,'openapi.alipay.com');
  assert.equal((await api('session')).user.until,0);
  const fields={total_amount:'9.90',app_id:'fixture-app',trade_status:'TRADE_SUCCESS',out_trade_no:order.id,seller_id:'fixture-seller',trade_no:'fixture-tid'};
  const signed=Object.keys(fields).sort().map(k=>k+'='+fields[k]).join('&');
  const signature=sign('sha256',Buffer.from(signed),provider.privateKey).toString('base64');
  const cb=await mf.dispatchFetch(site+'/api/pay/alipay/notify',{method:'POST',body:new URLSearchParams({...fields,sign:signature,sign_type:'RSA2'}).toString()});
  assert.equal(cb.status,200);assert.equal(await cb.text(),'success');
  const after=await api('session');
  assert(after.user.until>Date.now());
  assert.equal(after.user.orders[0].id,order.id);
  const saved=await api('clips',{title:'Notes',content:'This is a local test',tag:'Fixture'});
  assert.equal((await api('clips')).clips[0].id,saved.id);
  const qr=await api('orders',{term:'year',cents:9900,channel:'wechat'});
  assert.equal(qr.qr,'weixin://wxpay/bizpayurl?pr=no-payment');
  assert.equal((await api('session')).user.until,after.user.until);
  const readerCookie=cookie;
  assert.equal((await mf.dispatchFetch(site+'/api/admin/overview',{headers:{cookie}})).status,401);
  await api('admin/mac',{ticket:ticket(owner,site)});
  assert.match(cookie,/^__Host-folio_admin=/);
  assert.equal((await download()).status,303);
  const board=await api('admin/overview');
  assert.deepEqual(board.downloads,{today:1,accounts:1});
  const accounts=await api('admin/downloads',{});
  assert.equal(accounts.total,1);assert.equal(accounts.rows[0].nickname,'Local fixture');
  const events=await api('admin/downloads',{member:accounts.rows[0].member,view:'events'});
  assert.equal(events.requests,1);assert.equal(events.rows[0].version,'1.2');
  assert.equal((await api('admin/members',{status:'downloaded'})).rows[0].macCount,1);
  assert.equal(board.money.allCents,990);
  assert.equal(board.people.monthly,1);
  assert.equal(board.people.active,1);
  assert.equal(board.series.length,30);
  assert.equal((await api('admin/members',{status:'active'})).total,1);
  assert.equal((await api('admin/orders',{status:'pending'})).rows[0].id,qr.id);
  assert.equal((await api('admin/orders',{status:'paid'})).rows[0].id,order.id);
  assert.equal((await mf.dispatchFetch(site+'/api/clips',{headers:{cookie}})).status,401);
  const adminCookie=cookie;
  await api('admin/logout',{});
  assert.equal((await mf.dispatchFetch(site+'/api/admin/overview',{headers:{cookie:adminCookie}})).status,401);
  cookie=readerCookie;
  await api('auth/logout',{});
  assert.equal((await api('session')).user,null);
  assert.equal((await download({headers:{cookie:readerCookie}})).status,303);
});
