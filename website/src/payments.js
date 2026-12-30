import {base64, bytes, check, Problem, random, readText, unbase64} from './utils.js';

export const configKeys = {
  alipay:['ALIPAY_APP_ID','ALIPAY_SELLER_ID','ALIPAY_PRIVATE_KEY','ALIPAY_PUBLIC_KEY'],
  wechat:['WX_APP_ID','WX_MCH_ID','WX_SERIAL','WX_PRIVATE_KEY','WX_PLATFORM_KEY_ID','WX_PLATFORM_PUBLIC_KEY','WX_API_V3_KEY']
};
export function configured(env, channel) {
  return Object.hasOwn(configKeys,channel) && configKeys[channel].every(k => typeof env[k] === 'string' && env[k].trim());
}
export function offers(env) {
  const monthly = Number(env.MONTH_CENTS), annual = Number(env.YEAR_CENTS);
  const valid = [monthly,annual].every(n => Number.isSafeInteger(n) && n > 0 && n <= 1000000);
  const plans = valid ? [{id:'month',cents:monthly},{id:'year',cents:annual}] : [];
  const channels = env.FOLIO_CHECKOUT === 'live' && valid
    ? Object.keys(configKeys).filter(k => configured(env,k) && env.PAY_CHANNELS?.split(',').includes(k)) : [];
  return {plans, channels, notes:env.MEMBER_NOTES === 'enabled'};
}
const rsa = {name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'};
function importKey(pem, purpose) {
  const der = unbase64(pem.replace(/-----[A-Z ]+-----/g,'').replaceAll('\\n','').replace(/\s+/g,''));
  return crypto.subtle.importKey(purpose === 'sign' ? 'pkcs8' : 'spki',der,rsa,false,[purpose]);
}
async function sign(pem,data) {
  return base64(await crypto.subtle.sign(rsa,await importKey(pem,'sign'),bytes.encode(data)));
}
async function verify(pem,data,signature) {
  try {
    const ok = await crypto.subtle.verify(rsa,await importKey(pem,'verify'),unbase64(signature),bytes.encode(data));
    check(ok,401);
  } catch {throw new Problem(401,'支付签名验证失败。');}
}
const title = order => 'Folio Plus ' + (order.term === 'year' ? '年度会员' : '月度会员');
const utc8 = ms => new Date(ms + 8*3600000).toISOString().slice(0,19).replace('T',' ');
const notifyUrl = (env,channel) => env.SITE_ORIGIN + '/api/pay/' + channel + '/notify';
const gateway = 'https://openapi.alipay.com/gateway.do';
function canonical(fields) {
  return Object.keys(fields).sort().filter(k => fields[k] !== '').map(k => k + '=' + fields[k]).join('&');
}
async function alipayRequest(env, method, data, extra = {}) {
  const fields = {app_id:env.ALIPAY_APP_ID,method,format:'JSON',charset:'utf-8',sign_type:'RSA2',
    timestamp:utc8(Date.now()),version:'1.0',biz_content:JSON.stringify(data), ...extra};
  const signature = await sign(env.ALIPAY_PRIVATE_KEY,canonical(fields));
  return new URLSearchParams({...fields,sign:signature});
}
function alipayAmount(value) {
  check(typeof value === 'string' && /^\d{1,9}(\.\d{1,2})?$/.test(value));
  const [units,decimal=''] = value.split('.');
  return Number(units)*100 + Number(decimal.padEnd(2,'0'));
}
export async function alipayNotification(req,env) {
  check(configured(env,'alipay'),503);
  const form = new URLSearchParams(await readText(req,65536));
  for (const key of form.keys()) check(form.getAll(key).length === 1,400);
  const {sign,sign_type,...values} = Object.fromEntries(form);
  check(sign_type === 'RSA2' && sign,401);
  await verify(env.ALIPAY_PUBLIC_KEY,canonical(values),sign);
  check(values.app_id === env.ALIPAY_APP_ID && values.seller_id === env.ALIPAY_SELLER_ID && !values.refund_fee,400);
  if (!['TRADE_SUCCESS','TRADE_FINISHED'].includes(values.trade_status)) return null;
  return {id:values.out_trade_no, channel:'alipay', cents:alipayAmount(values.total_amount), transaction:values.trade_no};
}

async function verifyWechat(env, headers, body) {
  const stamp = headers.get('Wechatpay-Timestamp');
  const nonce = headers.get('Wechatpay-Nonce');
  const sig = headers.get('Wechatpay-Signature');
  check(headers.get('Wechatpay-Serial') === env.WX_PLATFORM_KEY_ID && sig && nonce &&
    /^\d+$/.test(stamp) && Math.abs(Number(stamp) - Date.now()/1000) < 300,401);
  await verify(env.WX_PLATFORM_PUBLIC_KEY,stamp + '\n' + nonce + '\n' + body + '\n',sig);
}

async function wechatApi(env,method,path,data) {
  const body = data ? JSON.stringify(data) : '';
  const stamp = Math.floor(Date.now()/1000), nonce = random(16);
  const sig = await sign(env.WX_PRIVATE_KEY,[method,path,stamp,nonce,body,''].join('\n'));
  const authorization = 'WECHATPAY2-SHA256-RSA2048 mchid="' + env.WX_MCH_ID + '",nonce_str="' + nonce +
    '",timestamp="' + stamp + '",serial_no="' + env.WX_SERIAL + '",signature="' + sig + '"';
  const resp = await fetch('https://api.mch.weixin.qq.com' + path,{
    method,body:body||undefined,signal:AbortSignal.timeout(9000),redirect:'manual',
    headers:{Authorization:authorization, Accept:'application/json','Content-Type':'application/json','User-Agent':'Folio/1.2','Wechatpay-Serial':env.WX_PLATFORM_KEY_ID}
  });
  const raw = await resp.text();
  check(resp.ok,502,'微信支付暂时无法完成请求，请稍后再试。');
  await verifyWechat(env,resp.headers,raw);
  return JSON.parse(raw);
}

function wechatPayment(payment,env) {
  check(payment.appid === env.WX_APP_ID && payment.mchid === env.WX_MCH_ID && payment.trade_type === 'NATIVE');
  if (payment.trade_state !== 'SUCCESS') return null;
  check(payment.amount?.currency === 'CNY' && Number.isInteger(payment.amount.total));
  return {channel:'wechat',id:payment.out_trade_no,transaction:payment.transaction_id,cents:payment.amount.total};
}
export async function wechatNotification(req,env) {
  check(configured(env,'wechat'),503);
  const body = await readText(req,65536);
  await verifyWechat(env,req.headers,body);
  const {event_type,resource} = JSON.parse(body);
  check(event_type === 'TRANSACTION.SUCCESS' && resource?.algorithm === 'AEAD_AES_256_GCM'
    && resource.original_type === 'transaction' && bytes.encode(env.WX_API_V3_KEY).length === 32);
  const key = await crypto.subtle.importKey('raw',bytes.encode(env.WX_API_V3_KEY),'AES-GCM',false,['decrypt']);
  const decoded = await crypto.subtle.decrypt({name:'AES-GCM',iv:bytes.encode(resource.nonce),
    additionalData:bytes.encode(resource.associated_data || ''),tagLength:128},key,unbase64(resource.ciphertext));
  const payment = wechatPayment(JSON.parse(new TextDecoder().decode(decoded)),env);
  check(payment);
  return payment;
}

export async function checkout(order,env) {
  check(offers(env).channels.includes(order.channel),503,'商户尚未开放该支付方式。');
  check(order.due > Date.now() && !order.paid,409,'订单已失效。');
  if (order.channel === 'alipay') {
    const fields = await alipayRequest(env,'alipay.trade.page.pay',{
      out_trade_no:order.id, product_code:'FAST_INSTANT_TRADE_PAY',
      total_amount:(order.cents/100).toFixed(2), subject:title(order), time_expire:utc8(order.due)
    },{notify_url:notifyUrl(env,'alipay'),return_url:env.SITE_ORIGIN + '/api/pay/return'});
    return {url:gateway + '?' + fields.toString()};
  }
  const data = await wechatApi(env,'POST','/v3/pay/transactions/native',{
    appid:env.WX_APP_ID,mchid:env.WX_MCH_ID,description:title(order),out_trade_no:order.id,
    time_expire:new Date(order.due).toISOString().slice(0,19) + '+00:00',
    notify_url:notifyUrl(env,'wechat'),amount:{total:order.cents,currency:'CNY'}
  });
  check(typeof data.code_url === 'string' && data.code_url.startsWith('weixin://wxpay/'),502);
  return {qr:data.code_url};
}

// Server-side reconciliation. Browser parameters and redirect URLs never grant membership.
export async function reconcile(order,env) {
  check(configured(env,order.channel),503);
  if (order.channel === 'wechat') {
    const info = await wechatApi(env,'GET','/v3/pay/transactions/out-trade-no/' + order.id + '?mchid=' + env.WX_MCH_ID);
    check(info.out_trade_no === order.id);
    return wechatPayment(info,env);
  }
  const params = await alipayRequest(env,'alipay.trade.query',{out_trade_no:order.id});
  const resp = await fetch(gateway, {method:'POST',body:params,redirect:'manual',signal:AbortSignal.timeout(9000),
    headers:{'Content-Type':'application/x-www-form-urlencoded;charset=utf-8'}});
  check(resp.ok,502);
  const body = await resp.text();
  const parsed = JSON.parse(body);
  const info = parsed.alipay_trade_query_response;
  // Verify the exact response bytes, without reserializing provider fields.
  const raw = body.match(/"alipay_trade_query_response"\s*:\s*(\{[\s\S]*\})\s*,\s*"sign"\s*:/)?.[1];
  check(raw && parsed.sign,502);
  await verify(env.ALIPAY_PUBLIC_KEY,raw,parsed.sign);
  check(JSON.stringify(JSON.parse(raw)) === JSON.stringify(info),502);
  if (info.code !== '10000' || !['TRADE_SUCCESS','TRADE_FINISHED'].includes(info.trade_status)) return null;
  check(info.out_trade_no === order.id && (!info.seller_user_id || info.seller_user_id === env.ALIPAY_SELLER_ID));
  return {id:order.id,channel:'alipay',cents:alipayAmount(info.total_amount),transaction:info.trade_no};
}
