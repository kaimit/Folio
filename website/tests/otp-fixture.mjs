// Isolated transports for tests and the local preview. Never imported by a deployed entry point.
import {randomBytes,randomInt} from 'node:crypto';

export function fixtureBindings() {
  return {
    FOLIO_OTP_SECRET:randomBytes(32).toString('hex'),
    OTP_EMAIL_DAILY_LIMIT:'80',RESEND_API_KEY:'simulated-mail',FOLIO_EMAIL_FROM:'login@folio.example',
    OTP_SMS_DAILY_LIMIT:'20',ALIYUN_SMS_KEY_ID:'simulated-sms',ALIYUN_SMS_KEY_SECRET:randomBytes(32).toString('hex'),
    ALIYUN_SMS_SIGN:'本机模拟',ALIYUN_SMS_TEMPLATE:'100001'
  };
}

export function transport(onMessage) {
  return async req=>{
    const url = new URL(req.url);
    if (req.method === 'POST' && req.url === 'https://api.resend.com/emails') {
      const mail = await req.json();
      const code = mail.text.match(/\b\d{6}\b/)?.[0];
      if (code && mail.html.includes(code)) {
        onMessage({channel:'email',code,address:mail.to[0],mail,req});
        return Response.json({id:crypto.randomUUID()});
      }
    }
    if (req.method === 'POST' && url.origin==='https://dypnsapi.aliyuncs.com' && req.headers.get('x-acs-action')==='SendSmsVerifyCode') {
      const code = String(randomInt(1000000)).padStart(6,'0');
      onMessage({channel:'sms',code,address:url.searchParams.get('PhoneNumber'),req});
      return Response.json({Success:true,Code:'OK',Model:{VerifyCode:code,BizId:'simulated'}});
    }
    return new Response(null,{status:403});
  };
}
