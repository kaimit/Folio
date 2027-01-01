import {bytes,check,Problem} from './utils.js';

export function dailyLimit(env,channel) {
  const limit = String(channel === 'email' ? env.OTP_EMAIL_DAILY_LIMIT : env.OTP_SMS_DAILY_LIMIT);
  return /^[1-9]\d{0,5}$/.test(limit) ? Number(limit) : 0;
}

export function loginMethods(env) {
  if (typeof env.FOLIO_OTP_SECRET !== 'string' || env.FOLIO_OTP_SECRET.length < 32) return [];
  const methods = [];
  if (dailyLimit(env,'email') && env.RESEND_API_KEY && /^[a-z0-9._+-]+@[a-z0-9.-]+\.[a-z]{2,}$/i.test(env.FOLIO_EMAIL_FROM))
    methods.push('email');
  if (dailyLimit(env,'sms') && env.VOLC_SMS_ACCESS_KEY_ID && env.VOLC_SMS_ACCESS_KEY_SECRET &&
    env.VOLC_SMS_SIGN && /^[\w-]+$/.test(env.VOLC_SMS_ACCOUNT || '') &&
    /^ST_[\w-]+$/.test(env.VOLC_SMS_TEMPLATE_ID || '')) methods.push('sms');
  return methods;
}

async function post(url,headers,body) {
  const res = await fetch(url,{method:'POST',redirect:'manual',headers,body,signal:AbortSignal.timeout(10000)});
  if (!res.ok) throw new Error('Delivery unavailable');
  return res.json();
}

function sixDigits() {
  // Reject the partial last group of one million to keep the distribution uniform.
  const word = new Uint32Array(1);
  do {crypto.getRandomValues(word);} while (word[0] >= 4294000000);
  return String(word[0] % 1000000).padStart(6,'0');
}

async function email(env,address,ttl,bind) {
  const code = sixDigits();
  const action = bind ? '绑定邮箱' : '登录';
  const intro = '你正在' + (bind ? '为 Folio 账户绑定邮箱' : '登录 Folio') + '。';
  const tip = '验证码 ' + ttl/60 + ' 分钟内有效。请勿转发或告诉他人。如果不是你本人操作，请忽略这封邮件。';
  const result = await post('https://api.resend.com/emails',{
    Authorization:'Bearer ' + env.RESEND_API_KEY,'Content-Type':'application/json',
    'User-Agent':'Folio/1.2','Idempotency-Key':crypto.randomUUID()
  },JSON.stringify({
    from:'Folio <' + env.FOLIO_EMAIL_FROM + '>',to:[address],subject:'Folio ' + action + '验证码',
    text:intro + '\n\n验证码为 ' + code + '\n\n' + tip,
    html:'<div style="max-width:480px;margin:auto;padding:32px 20px;color:#102f37;font:16px/1.7 sans-serif">' +
      '<strong style="font-size:24px;color:#006f67">Folio</strong><p>' + intro + '</p>' +
      '<div style="background:#edf6f2;border-radius:16px;padding:14px;text-align:center;font-size:32px;letter-spacing:.22em;font-weight:bold">' +
      code + '</div><p style="font-size:14px;color:#47646a">' + tip + '</p></div>'
  }));
  if (typeof result?.id === 'string' && result.id) return code;
}

const hex = buffer => Array.from(new Uint8Array(buffer),n=>n.toString(16).padStart(2,'0')).join('');
const sha256 = async value => hex(await crypto.subtle.digest('SHA-256',bytes.encode(value)));
async function hmac(secret,value) {
  const key=await crypto.subtle.importKey('raw',secret,{name:'HMAC',hash:'SHA-256'},false,['sign']);
  return crypto.subtle.sign('HMAC',key,bytes.encode(value));
}

// Volcengine SMS OpenAPI v4. Keep credentials, the recipient and the OTP out of the URL.
async function sms(env,address) {
  if (!/^1[3-9]\d{9}$/.test(address)) return;
  const code=sixDigits();
  const body=JSON.stringify({SmsAccount:env.VOLC_SMS_ACCOUNT,Sign:env.VOLC_SMS_SIGN,
    TemplateID:env.VOLC_SMS_TEMPLATE_ID,TemplateParam:JSON.stringify({code}),PhoneNumbers:address});
  const host='sms.volcengineapi.com', query='Action=SendSms&Version=2020-01-01';
  const date=new Date().toISOString().replace(/[:-]|\.\d{3}/g,'');
  const scope=[date.slice(0,8),'cn-north-1','volcSMS','request'];
  const hash=await sha256(body);
  const headers={host,'x-content-sha256':hash,'x-date':date};
  const signed=Object.keys(headers).join(';');
  const block=Object.entries(headers).map(([key,value])=>key+':'+value+'\n').join('');
  const canonical=['POST','/',query,block,signed,hash].join('\n');
  const input=['HMAC-SHA256',date,scope.join('/'),await sha256(canonical)].join('\n');
  let key=bytes.encode(env.VOLC_SMS_ACCESS_KEY_SECRET);
  for (const part of scope) key=await hmac(key,part);
  const signature=hex(await hmac(key,input));
  headers.Authorization='HMAC-SHA256 Credential='+env.VOLC_SMS_ACCESS_KEY_ID+'/'+scope.join('/')+
    ', SignedHeaders='+signed+', Signature='+signature;
  headers['Content-Type']='application/json;charset=utf-8';
  const result=await post('https://'+host+'/?'+query,headers,body);
  // SendSms can return a business error with HTTP 200 and a MessageID array.
  const metadata=result?.ResponseMetadata, ids=result?.Result?.MessageID;
  if (metadata?.RequestId && metadata.Action==='SendSms' && !metadata.Error &&
      Array.isArray(ids) && ids.length===1 && typeof ids[0]==='string' && ids[0].trim()) return code;
}

export async function deliver(env,channel,address,ttl,bind) {
  check(loginMethods(env).includes(channel),503,'验证码登录暂时不可用。');
  try {
    const code = await (channel === 'email' ? email(env,address,ttl,bind) : sms(env,address));
    if (typeof code === 'string' && /^\d{6}$/.test(code)) return code;
  } catch {
    // Provider errors may include destinations, credentials or OTPs. Never surface or log them.
  }
  throw new Problem(503,'验证码发送失败，请稍后重试或选择其他登录方式。');
}
