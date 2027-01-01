// Isolated transports for tests and the local preview. Never imported by a deployed entry point.
import {randomBytes} from 'node:crypto';

export function fixtureBindings() {
  return {
    FOLIO_OTP_SECRET:randomBytes(32).toString('hex'),
    OTP_EMAIL_DAILY_LIMIT:'80',RESEND_API_KEY:'simulated-mail',FOLIO_EMAIL_FROM:'login@folio.example',
    OTP_SMS_DAILY_LIMIT:'20',VOLC_SMS_ACCESS_KEY_ID:'simulated-sms',VOLC_SMS_ACCESS_KEY_SECRET:randomBytes(32).toString('hex'),
    VOLC_SMS_ACCOUNT:'folio-preview',VOLC_SMS_SIGN:'本机模拟',VOLC_SMS_TEMPLATE_ID:'ST_simulated'
  };
}

export function transport(onMessage) {
  return async req=>{
    if (req.method === 'POST' && req.url === 'https://api.resend.com/emails') {
      const mail = await req.json();
      const code = mail.text.match(/\b\d{6}\b/)?.[0];
      if (code && mail.html.includes(code)) {
        onMessage({channel:'email',code,address:mail.to[0],mail,req});
        return Response.json({id:crypto.randomUUID()});
      }
    }
    if (req.method === 'POST' && req.url==='https://sms.volcengineapi.com/?Action=SendSms&Version=2020-01-01') {
      const body=await req.text(), sms=JSON.parse(body);
      const {code}=JSON.parse(sms.TemplateParam);
      if (!/^\d{6}$/.test(code) || !/^1[3-9]\d{9}$/.test(sms.PhoneNumbers)) return new Response(null,{status:400});
      onMessage({channel:'sms',code,address:sms.PhoneNumbers,req,body});
      return Response.json({ResponseMetadata:{Action:'SendSms',RequestId:crypto.randomUUID(),Version:'2020-01-01',
        Region:'cn-north-1',Service:'volcSMS'},Result:{MessageID:[crypto.randomUUID()]}});
    }
    return new Response(null,{status:403});
  };
}
