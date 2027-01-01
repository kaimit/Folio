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
  if (dailyLimit(env,'sms') && env.ALIYUN_SMS_KEY_ID && env.ALIYUN_SMS_KEY_SECRET &&
    env.ALIYUN_SMS_SIGN && env.ALIYUN_SMS_TEMPLATE) methods.push('sms');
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
    'Idempotency-Key':crypto.randomUUID()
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
const encode = value => encodeURIComponent(value).replace(/[!'()*]/g,c=>'%'+c.charCodeAt(0).toString(16).toUpperCase());

// Aliyun PNVS uses RPC POST with a signed query. Let PNVS generate the code so it never enters the URL.
async function sms(env,address,ttl) {
  const host = 'dypnsapi.aliyuncs.com';
  const args = {PhoneNumber:address,CountryCode:'86',SignName:env.ALIYUN_SMS_SIGN,TemplateCode:env.ALIYUN_SMS_TEMPLATE,
    TemplateParam:JSON.stringify({code:'##code##',min:String(ttl/60)}),CodeLength:6,ValidTime:ttl,
    Interval:60,CodeType:1,ReturnVerifyCode:true};
  const query = Object.keys(args).sort().map(k=>k+'='+encode(args[k])).join('&');
  const headers = {host,'x-acs-action':'SendSmsVerifyCode','x-acs-version':'2017-05-25',
    'x-acs-date':new Date().toISOString().slice(0,19)+'Z','x-acs-signature-nonce':crypto.randomUUID(),
    'x-acs-content-sha256':await sha256('')};
  const names = Object.keys(headers).sort();
  const signed = names.join(';');
  const canonical = ['POST','/',query,names.map(n=>n+':'+headers[n]+'\n').join(''),signed,headers['x-acs-content-sha256']].join('\n');
  const algorithm = 'ACS3-HMAC-SHA256';
  const key = await crypto.subtle.importKey('raw',bytes.encode(env.ALIYUN_SMS_KEY_SECRET),{name:'HMAC',hash:'SHA-256'},false,['sign']);
  const signature = hex(await crypto.subtle.sign('HMAC',key,bytes.encode(algorithm+'\n'+await sha256(canonical))));
  headers.Authorization = algorithm+' Credential='+env.ALIYUN_SMS_KEY_ID+',SignedHeaders='+signed+',Signature='+signature;
  const result = await post('https://'+host+'/?'+query,headers);
  if (result?.Code === 'OK' && result.Success === true) return result.Model?.VerifyCode;
}

export async function deliver(env,channel,address,ttl,bind) {
  check(loginMethods(env).includes(channel),503,'验证码登录暂时不可用。');
  try {
    const code = await (channel === 'email' ? email(env,address,ttl,bind) : sms(env,address,ttl));
    if (typeof code === 'string' && /^\d{6}$/.test(code)) return code;
  } catch {
    // Provider errors may include destinations, credentials or OTPs. Never surface or log them.
  }
  throw new Problem(503,'验证码发送失败，请稍后重试或选择其他登录方式。');
}
