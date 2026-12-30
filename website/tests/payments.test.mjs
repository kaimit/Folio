import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign,verify,createCipheriv,randomBytes} from 'node:crypto';
import {Client,env,newStore,SITE_ORIGIN} from './util.mjs';
import {checkout,offers,reconcile} from '../src/payments.js';
import {handleAPI} from '../src/api.js';
import {addTerm} from '../src/utils.js';

// Ephemeral fixtures only. No network calls or production merchant credentials.
function pair(){
  return generateKeyPairSync('rsa',{modulusLength:2048,publicKeyEncoding:{type:'spki',format:'pem'},privateKeyEncoding:{type:'pkcs8',format:'pem'}});
}
const merchant=pair(), provider=pair();
const config={...env,FOLIO_CHECKOUT:'live',PAY_CHANNELS:'alipay,wechat',
  ALIPAY_APP_ID:'demo-app', ALIPAY_SELLER_ID:'demo-seller',ALIPAY_PRIVATE_KEY:merchant.privateKey, ALIPAY_PUBLIC_KEY:provider.publicKey,
  WX_APP_ID:'demo-wechat-app', WX_MCH_ID:'demo-merchant', WX_PRIVATE_KEY:merchant.privateKey, WX_API_V3_KEY:randomBytes(16).toString('hex'),
  WX_SERIAL:'demo-serial',WX_PLATFORM_KEY_ID:'demo-key',WX_PLATFORM_PUBLIC_KEY:provider.publicKey};
const signData=data=>sign('sha256',Buffer.from(data),provider.privateKey).toString('base64');
const ordered = obj => Object.entries(obj).sort(([a],[b])=>a>b?1:-1).map(([k,v])=>k+'='+v).join('&');
async function orderData(channel='alipay',term='month') {
  const db=newStore(); const client=new Client(db,config);
  await client.register('测试');
  const {id}=db.one('SELECT id FROM accounts');
  const order=db.openOrder(id,channel,term,term==='month'?990:9900,Date.now());
  return {db,client,order};
}
function aliReq(order,overrides={},valid=true) {
  const fields={app_id:config.ALIPAY_APP_ID,seller_id:config.ALIPAY_SELLER_ID,trade_status:'TRADE_SUCCESS',
    total_amount:'9.90',out_trade_no:order.id,trade_no:'example-ali-no',...overrides};
  return new Request(SITE_ORIGIN+'/api/pay/alipay/notify',{method:'POST',body:new URLSearchParams({...fields,sign_type:'RSA2',
    sign:signData(ordered(fields)+(valid?'':'-invalid'))})});
}
const wxSignedHeaders = body => {
  const ts=Math.floor(Date.now()/1000), nonce='test-nonce';
  return {'Wechatpay-Serial':config.WX_PLATFORM_KEY_ID,'Wechatpay-Timestamp':String(ts),'Wechatpay-Nonce':nonce,
    'Wechatpay-Signature':signData(ts+'\n'+nonce+'\n'+body+'\n')};
};
function wxReq(order,extra={},valid=true){
  const data={appid:config.WX_APP_ID,mchid:config.WX_MCH_ID,trade_state:'SUCCESS',trade_type:'NATIVE',out_trade_no:order.id,
    transaction_id:'example-wx-no',amount:{total:9900,currency:'CNY'},...extra};
  const nonce='test-nonce12',aad='transaction';
  const cipher=createCipheriv('aes-256-gcm',Buffer.from(config.WX_API_V3_KEY),nonce);
  cipher.setAAD(Buffer.from(aad));
  const ciphertext=Buffer.concat([cipher.update(JSON.stringify(data)),cipher.final(),cipher.getAuthTag()]).toString('base64');
  const payload=JSON.stringify({event_type:'TRANSACTION.SUCCESS',resource:{algorithm:'AEAD_AES_256_GCM',original_type:'transaction',associated_data:aad,nonce,ciphertext}});
  return new Request(SITE_ORIGIN+'/api/pay/wechat/notify',{method:'POST',body:payload,headers:wxSignedHeaders(payload+(valid?'':'a'))});
}
test('no configured live merchant means no checkout or fake membership',async()=>{
  const db=newStore();const client=new Client(db);await client.register();
  assert.deepEqual(offers(env).channels,[]);
  assert.deepEqual(offers({...env,FOLIO_CHECKOUT:'live',PAY_CHANNELS:'alipay,wechat'}).channels,[]);
  assert.deepEqual(offers({...config,FOLIO_CHECKOUT:'off'}).channels,[]);
  assert.equal((await client.send('orders',{term:'month',channel:'alipay',cents:990})).status,503);
  assert.equal(db.many('SELECT id FROM orders').length,0);
  assert.equal((await client.send('session')).body.user.until,0);
});
test('server price, order reuse, payment signature, isolation, and URL never activating Plus',async()=>{
  const {db,client,order}=await orderData();
  const req={term:'month',channel:'alipay',cents:990};
  assert.equal((await client.send('orders',{...req,cents:1})).status,409);
  const res=await client.send('orders',req);
  assert.equal(res.status,200);assert.equal(res.body.id,order.id);
  const url=new URL(res.body.url), {sign:sig,...params}=Object.fromEntries(url.searchParams);
  assert.equal(url.origin,'https://openapi.alipay.com');
  assert.equal(params.method,'alipay.trade.page.pay');
  assert.equal(JSON.parse(params.biz_content).total_amount,'9.90');
  assert(verify('sha256',Buffer.from(ordered(params)),merchant.publicKey,Buffer.from(sig,'base64')));
  assert.equal((await client.send('orders/'+order.id+'?paid=true')).body.paid,null);
  const other=new Client(db,config);await other.register('其他');
  assert.equal((await other.send('orders/'+order.id)).status,404);
  assert.equal((await client.send('session')).body.user.until,0);
});
test('Alipay RSA2 callback verifies seller, amount, signature and is idempotent',async()=>{
  const {db,order,client}=await orderData();
  const send=req=>handleAPI(db,req,config);
  assert.equal((await send(aliReq(order,{},false))).status,401);
  for(const change of [{seller_id:'unknown'},{app_id:'wrong'},{total_amount:'1.00'},{out_trade_no:'absent'}])
    assert((await send(aliReq(order,change))).status>=400);
  assert.equal((await client.send('session')).body.user.until,0);
  assert.equal(await (await send(aliReq(order))).text(),'success');
  const end=db.one('SELECT paid_until FROM accounts').paid_until;
  assert.equal(end,addTerm(db.one('SELECT paid FROM orders').paid,'month'));
  assert.equal((await send(aliReq(order))).status,200);
  assert.equal((await client.send('session')).body.user.until,end);
  const next=db.openOrder(order.uid,'alipay','month',990,Date.now());
  assert.equal((await send(aliReq(next))).status,409);
  assert.equal((await send(aliReq(next,{trade_no:'another-transaction'}))).status,200);
  assert.equal((await client.send('session')).body.user.until,addTerm(end,'month'));
});
test('WeChat Native request/response and verified encrypted callback grant only one year',async(t)=>{
  const {db,order,client}=await orderData('wechat','year');
  t.mock.method(globalThis,'fetch',async(url,init)=>{
    assert.equal(url,'https://api.mch.weixin.qq.com/v3/pay/transactions/native');
    const fields=Object.fromEntries([...init.headers.Authorization.matchAll(/(\w+)="([^"]+)"/g)].map(m=>[m[1],m[2]]));
    const data=['POST',new URL(url).pathname,fields.timestamp,fields.nonce_str,init.body,''].join('\n');
    assert(verify('sha256',Buffer.from(data),merchant.publicKey,Buffer.from(fields.signature,'base64')));
    assert.equal(JSON.parse(init.body).amount.total,9900);
    const payload=JSON.stringify({code_url:'weixin://wxpay/bizpayurl?pr=fixture'});
    return new Response(payload,{headers:wxSignedHeaders(payload)});
  });
  assert.equal((await checkout(order,config)).qr,'weixin://wxpay/bizpayurl?pr=fixture');
  const send=req=>handleAPI(db,req,config);
  assert.equal((await send(wxReq(order,{},false))).status,401);
  for(const bad of [{appid:'other'},{mchid:'wrong'},{amount:{total:9900,currency:'USD'}},{amount:{total:9899,currency:'CNY'}}])
    assert((await send(wxReq(order,bad))).status>=400);
  assert.equal((await client.send('session')).body.user.until,0);
  assert.equal((await send(wxReq(order))).status,204);
  assert.equal((await send(wxReq(order))).status,204);
  const row=db.one('SELECT paid,paid_until FROM orders');
  assert.equal(row.paid_until,addTerm(row.paid,'year'));
  assert.equal((await client.send('session')).body.user.until,row.paid_until);
});
test('signed provider-side query recovers an Alipay payment, never trusting return parameters',async t=>{
  const {order,client}=await orderData();
  t.mock.method(globalThis,'fetch',async(url,init)=>{
    assert.equal(init.body.get('method'),'alipay.trade.query');
    const body=JSON.stringify({code:'10000',trade_status:'TRADE_SUCCESS',out_trade_no:order.id,trade_no:'q1',total_amount:'9.90'});
    return new Response('{"alipay_trade_query_response":'+body+',"sign":"'+signData(body)+'"}');
  });
  assert.equal((await reconcile(order,config)).cents,990);
  assert.equal((await client.send('orders/'+order.id+'/refresh',{})).status,200);
  assert((await client.send('session')).body.user.until>Date.now());
});
