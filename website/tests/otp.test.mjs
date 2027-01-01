import assert from 'node:assert/strict';
import test from 'node:test';
import {createHash,createHmac,randomBytes} from 'node:crypto';
import {Client,env,newStore} from './util.mjs';
import {fixtureBindings,transport} from './otp-fixture.mjs';
import {day} from '../src/utils.js';
import {loginMethods} from '../src/delivery.js';
import {validate} from '../scripts/otp-configure.mjs';

const email = {channel:'email',contact:'  Reader+Test@Example.test ',purpose:'login'};
const sms = {channel:'sms',contact:'+86 138 0000 1234',purpose:'login'};
const send = (c,r=email,headers)=>c.send('auth/send-otp',r,headers);
const verify = (c,r,code)=>c.send('auth/verify-otp',{...r,code});
function setup(t) {
  const db = newStore(), config = {...env,...fixtureBindings()}, out = [];
  const stub = transport(msg=>out.push(msg));
  const fetch = t.mock.method(globalThis,'fetch',(url,opts)=>stub(new Request(url,opts)));
  const client = ()=>new Client(db,config);
  return {db,config,out,fetch,client,a:client(),b:client()};
}
const resetCooldown = db=>db.run("DELETE FROM throttle WHERE key LIKE 'otp:wait:%'");

test('configuration accepts independent channels only and cannot replace account secrets, owner settings or payments',()=>{
  const mail={FOLIO_EMAIL_FROM:'login@folio.example',OTP_EMAIL_DAILY_LIMIT:'5',RESEND_API_KEY:'re_'+randomBytes(20).toString('hex')};
  const {FOLIO_OTP_SECRET,RESEND_API_KEY,FOLIO_EMAIL_FROM,OTP_EMAIL_DAILY_LIMIT,...phone}=fixtureBindings();
  assert.deepEqual(validate(mail),mail);assert.deepEqual(validate(phone),phone);
  assert.deepEqual(validate({...mail,...phone}),{...mail,...phone});
  assert.deepEqual(validate({OTP_SMS_DAILY_LIMIT:'0'}),{OTP_SMS_DAILY_LIMIT:'0'});
  for(const input of [{},null,[],{...phone,FOLIO_OTP_SECRET},{...phone,FOLIO_ADMIN_PUBLIC_KEY:'change'},
      {...mail,FOLIO_CHECKOUT:'live'},{...mail,RESEND_API_KEY:'<missing>'},{...mail,OTP_EMAIL_DAILY_LIMIT:'-5'},
      {...phone,VOLC_SMS_TEMPLATE_ID:'not-a-template'},{...phone,VOLC_SMS_ACCESS_KEY_ID:''},
      {...phone,VOLC_SMS_SIGN:'【本机模拟】'},{...phone,VOLC_SMS_ACCOUNT:''},{OTP_EMAIL_DAILY_LIMIT:'10'}]) {
    assert.throws(()=>validate(input));
  }
});

test('OTP methods stay off until their own sender, secret and explicit budget are complete',async t=>{
  const {db,config,fetch,a}=setup(t);
  assert.deepEqual((await new Client(db).send('session')).body.loginMethods,[]);
  assert.deepEqual((await a.send('session')).body.loginMethods,['email','sms']);
  assert.deepEqual(loginMethods({...config,OTP_SMS_DAILY_LIMIT:'0'}),['email']);
  assert.deepEqual(loginMethods({...config,RESEND_API_KEY:''}),['sms']);
  assert.deepEqual(loginMethods({...config,FOLIO_OTP_SECRET:'short'}),[]);
  assert.deepEqual(loginMethods({...config,OTP_EMAIL_DAILY_LIMIT:'2.5',VOLC_SMS_TEMPLATE_ID:''}),[]);
  for (const key of ['VOLC_SMS_ACCESS_KEY_ID','VOLC_SMS_ACCESS_KEY_SECRET','VOLC_SMS_SIGN','VOLC_SMS_ACCOUNT','VOLC_SMS_TEMPLATE_ID']) {
    assert.deepEqual(loginMethods({...config,[key]:''}),['email']);
  }
  assert.equal((await send(new Client(db))).status,503);
  for (const contact of ['x@y','a..b@mail.co','x@-y.z.com','multiple@x.com,foo@x.com','x@y.z\nBcc: a@x.com']) {
    assert.equal((await send(a,{...email,contact})).status,400);
  }
  for (const contact of ['+44 1234567890','12000000000','138000012345']) assert.equal((await send(a,{...sms,contact})).status,400);
  assert.equal((await send(a,{...email,purpose:'bind'})).status,409);
  assert.equal((await send(a,email,{Origin:'https://example.org'})).status,403);
  assert.equal(fetch.mock.callCount(),0);
});

test('mail verifies once, first use creates an account and subsequent devices resume it by normalized identity',async t=>{
  const {db,a,b,out}=setup(t);
  const first=await send(a);
  assert.equal(first.status,200);
  assert.deepEqual(first.body,{hint:'re***@example.test',expiresIn:300,retryAfter:60});
  assert.match(first.cookie,/^__Host-folio_otp=.+; Path=\/; HttpOnly; SameSite=Strict; Max-Age=300; Secure/);
  const {address,code,mail,req}=out[0];
  assert.equal(address,'reader+test@example.test');
  assert.match(code,/^\d{6}$/);
  assert.equal(req.headers.get('authorization'),'Bearer simulated-mail');
  assert.match(req.headers.get('user-agent'),/^Folio\/\d+\.\d+/);
  assert.ok(req.headers.get('idempotency-key'));
  assert.equal(mail.from,'Folio <login@folio.example>');
  assert.equal(mail.subject,'Folio 登录验证码');
  assert.deepEqual(mail.to,[address]);
  assert.ok(!mail.subject.includes(code));
  assert.equal(db.one('SELECT COUNT(*) n FROM accounts').n,0);
  assert.equal((await verify(b,email,code)).status,400);
  assert.equal((await verify(a,{...email,contact:'other@example.test'},code)).status,400);
  const success=await verify(a,email,code);
  assert.equal(success.status,200);
  assert.match(success.cookie,/^__Host-folio_session=/);
  assert.equal(success.body.code,undefined);
  assert.deepEqual(success.body.user.contacts,{email:first.body.hint});
  assert.equal(db.one('SELECT COUNT(*) n FROM otp_challenges').n,0);
  for (const table of ['login_contacts','accounts','throttle']) assert.ok(!JSON.stringify(db.many('SELECT * FROM '+table)).includes(address));
  assert.equal((await a.send('auth/nickname',{name:'北岸'})).status,200);
  await a.send('auth/logout',{});
  assert.equal((await verify(a,email,code)).status,400);
  resetCooldown(db);
  assert.equal((await send(b,{...email,contact:address})).status,200);
  assert.equal((await verify(b,email,out[1].code)).body.user.nickname,'北岸');
  assert.equal(db.one('SELECT COUNT(*) n FROM accounts').n,1);
});

test('legacy member binds both channels and retains membership, notes, downloads and legacy sign-in',async t=>{
  const {db,a,b,config,out,client}=setup(t);
  const old=(await a.register('小舟')).body.code;
  const {id}=db.one('SELECT id FROM accounts');
  const until=Date.now()+day;
  db.run('UPDATE accounts SET paid_until=?',until);
  db.run('INSERT INTO mac_downloads(uid,version,started) VALUES(?,?,?)',id,'1.2',Date.now());
  await a.send('clips',{title:'原摘录',content:'一段内容'});
  for (const req of [sms,email]) {
    const bind={...req,purpose:'bind'};
    assert.equal((await send(a,req)).status,409);
    assert.equal((await send(a,bind)).status,200);
    const code=out.at(-1).code;
    assert.equal((await verify(a,req,code)).status,409);
    assert.equal((await verify(a,bind,code)).status,200);
    assert.equal((await send(a,bind)).status,409);
  }
  const {address,req,body,code}=out[0];
  assert.equal(address,'13800001234');
  assert.equal(req.url,'https://sms.volcengineapi.com/?Action=SendSms&Version=2020-01-01');
  assert.match(code,/^\d{6}$/);
  assert.deepEqual(JSON.parse(body),{PhoneNumbers:address,TemplateID:config.VOLC_SMS_TEMPLATE_ID,
    TemplateParam:JSON.stringify({code}),SmsAccount:config.VOLC_SMS_ACCOUNT,Sign:config.VOLC_SMS_SIGN});
  assert.equal(req.headers.get('content-type'),'application/json;charset=utf-8');
  const signed='host;x-content-sha256;x-date';
  const stamp=req.headers.get('x-date');
  assert.match(stamp,/^\d{8}T\d{6}Z$/);
  const sha=str=>createHash('sha256').update(str).digest('hex');
  const hash=sha(body);
  assert.equal(req.headers.get('x-content-sha256'),hash);
  const message='POST\n/\nAction=SendSms&Version=2020-01-01\nhost:sms.volcengineapi.com\nx-content-sha256:'+hash+
    '\nx-date:'+stamp+'\n\n'+signed+'\n'+hash;
  const scope=stamp.slice(0,8)+'/cn-north-1/volcSMS/request';
  const key=scope.split('/').reduce((key,part)=>createHmac('sha256',key).update(part).digest(),config.VOLC_SMS_ACCESS_KEY_SECRET);
  const signature=createHmac('sha256',key).update(['HMAC-SHA256',stamp,scope,sha(message)].join('\n')).digest('hex');
  assert.equal(req.headers.get('Authorization'),'HMAC-SHA256 Credential=simulated-sms/'+scope+
    ', SignedHeaders='+signed+', Signature='+signature);
  assert.equal(out[1].mail.subject,'Folio 绑定邮箱验证码');
  assert.equal((await a.send('session')).body.user.contacts.sms,'138****1234');
  resetCooldown(db);
  for (const method of [email,{...sms,contact:address}]) {
    assert.equal((await send(b,method)).status,200);
    const {user}=(await verify(b,method,out.at(-1).code)).body;
    assert.equal(user.nickname,'小舟');assert.equal(user.until,until);
    assert.equal((await b.send('clips')).body.clips[0].title,'原摘录');
    await b.send('auth/logout',{});
  }
  assert.equal(db.one('SELECT COUNT(*) n FROM accounts').n,1);
  assert.equal(db.one('SELECT uid FROM mac_downloads').uid,id);
  assert.equal((await client().send('auth/login-code',{code:old})).body.user.nickname,'小舟');
});

test('concurrent submissions consume exactly one challenge, and contacts cannot move between accounts',async t=>{
  const {a,b,db,out}=setup(t);
  await send(a);
  const results=await Promise.all([verify(a,email,out[0].code),verify(a,email,out[0].code)]);
  assert.deepEqual(results.map(r=>r.status).sort(),[200,400]);
  assert.equal(db.one('SELECT COUNT(*) n FROM sessions').n,1);
  await b.register('其他人');
  const bind={...email,purpose:'bind'};
  resetCooldown(db);
  assert.equal((await send(b,bind)).status,200);
  assert.equal((await verify(b,bind,out[1].code)).status,409);
  assert.equal((await verify(b,bind,out[1].code)).status,400);
  assert.deepEqual((await b.send('session')).body.user.contacts,{});
  assert.equal(db.one('SELECT COUNT(*) n FROM login_contacts').n,1);
});

test('resend, expiry, attempts and per-destination limits are enforced in storage',async t=>{
  const {a,b,db,out}=setup(t);
  assert.equal((await send(a)).status,200);
  assert.equal((await send(b)).status,429);
  assert.equal(out.length,1);
  resetCooldown(db);
  assert.equal((await send(b)).status,200);
  assert.equal((await verify(a,email,out[0].code)).status,400);
  const wrong=out[1].code==='123456'?'000000':'123456';
  for(let i=1;i<=5;i++) assert.equal((await verify(b,email,wrong)).status,400);
  assert.equal((await verify(b,email,out[1].code)).status,400);
  resetCooldown(db);
  await send(a);db.run('UPDATE otp_challenges SET expires=0');
  assert.equal((await verify(a,email,out[2].code)).status,400);
  db.sweep(Date.now()+301000);
  assert.equal(db.one('SELECT COUNT(*) n FROM otp_challenges').n,0);
  for(let i=0;i<2;i++){resetCooldown(db);assert.equal((await send(a)).status,200);}
  resetCooldown(db);assert.equal((await send(b)).status,429);
  assert.equal(db.one('SELECT COUNT(*) n FROM accounts').n,0);
});

test('provider errors fail closed and the daily cap is reserved before the network call',async t=>{
  const {a,b,config,out,fetch,db}=setup(t);
  config.OTP_EMAIL_DAILY_LIMIT='1';
  fetch.mock.mockImplementation(async()=>{throw new Error('private request details');});
  const failure=await send(a);
  assert.equal(failure.status,503);
  assert.ok(!failure.cookie && !JSON.stringify(failure.body).includes('private'));
  assert.equal((await send(b,{...email,contact:'other@example.test'})).status,429);
  fetch.mock.mockImplementation(async()=>Response.json({ResponseMetadata:{Action:'SendSms',RequestId:'test',
    Error:{Code:'RE:0001',Message:'private request details'}},Result:{MessageID:['could-look-successful']}}));
  assert.equal((await send(a,sms)).status,503);
  assert.equal(db.one('SELECT COUNT(*) n FROM otp_challenges').n,0);
  assert.equal(out.length,0);
  assert.equal(fetch.mock.callCount(),2);
});

test('Volcengine requires a successful SendSms acknowledgement for exactly one recipient',async t=>{
  const {a,fetch,db}=setup(t);
  const ack={ResponseMetadata:{RequestId:'test',Action:'SendSms'},Result:{MessageID:['accepted']}};
  for (const [i,bad] of [
    {},{Result:ack.Result},{...ack,ResponseMetadata:{Action:'SendSms'}},
    {...ack,ResponseMetadata:{RequestId:'test',Action:'Other'}},
    {...ack,Result:{MessageID:[]}}, {...ack,Result:{MessageID:['   ']}},
    {...ack,Result:{MessageID:['one','two']}},{...ack,Result:{MessageID:'invalid'}},
    {...ack,ResponseMetadata:{...ack.ResponseMetadata,Error:{Code:'RE:0005',Message:'private'}}}
  ].entries()) {
    fetch.mock.mockImplementation(async()=>Response.json(bad));
    const res=await send(a,{...sms,contact:'1380000111'+i});
    assert.equal(res.status,503);
    assert.equal(res.cookie,null);
    assert.doesNotMatch(JSON.stringify(res.body),/private|RE:0005/);
  }
  assert.equal(db.one('SELECT COUNT(*) n FROM otp_challenges').n,0);
  assert.equal(db.one('SELECT COUNT(*) n FROM accounts').n,0);
  assert.equal((await send(a,{...sms,contact:'13800001111,13900002222'})).status,400);
  assert.equal(fetch.mock.callCount(),9);
});

test('binding requires the original signed-in session, and a changed contact key fails closed',async t=>{
  const {a,b,db,out,config}=setup(t);
  const old=(await a.register()).body.code;
  const bind={...email,purpose:'bind'};
  await send(a,bind);
  await a.send('auth/logout',{});
  assert.equal((await verify(a,email,out[0].code)).status,400);
  await a.send('auth/login-code',{code:old});
  assert.equal((await verify(a,bind,out[0].code)).status,400);
  resetCooldown(db);
  await send(a,bind);
  assert.equal((await verify(a,bind,out[1].code)).status,200);
  config.FOLIO_OTP_SECRET=randomBytes(32).toString('hex');
  assert.equal((await send(b,sms)).status,503);
  assert.equal(out.length,2);
});
