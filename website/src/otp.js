import {bytes,check,cookie,day,digest,hour,json,random,readerName,readCookie,text,unbase64,url64} from './utils.js';
import {dailyLimit,deliver,loginMethods} from './delivery.js';

const ttl = 300, cooldown = 60, maxAttempts = 5;
const unavailable = '验证码登录暂时不可用，请稍后重试。';
const stale = '验证码已失效，请重新获取。';
const changed = '登录状态有变化，请重新打开账户。';

function destination(channel,value) {
  if (channel === 'sms') {
    const address = text(value,32,'手机号',true).replace(/[ ()-]/g,'').replace(/^(\+86|0086)/,'');
    check(/^1[3-9]\d{9}$/.test(address),400,'请输入 11 位中国大陆手机号。');
    return {address,hint:address.slice(0,3) + '****' + address.slice(-4)};
  }
  const address = text(value,254,'邮箱',true).toLowerCase();
  const [name,host] = address.split('@');
  check(name.length <= 64 && /^[a-z0-9!#$%&'*+/=?^_{}|~-]+(?:\.[a-z0-9!#$%&'*+/=?^_{}|~-]+)*@(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/.test(address),
    400,'请输入完整的邮箱地址。');
  return {address,hint:name.slice(0,Math.min(2,Math.max(1,name.length-1))) + '***@' + host};
}

function reserve(db,ctx,channel,target) {
  const {address,now,env} = ctx;
  // Reserve before yielding to the provider. A timed-out request may still be billable.
  db.atomic(() => {
    db.limit('otp:wait:' + target,1,cooldown*1000,now);
    db.limit('otp:hour:' + target,5,hour,now);
    db.limit('otp:day:' + target,10,day,now);
    db.limit('otp:ip:' + address,15,hour,now);
    const start = Math.floor(now/day)*day;
    db.limit('otp:budget:' + channel + ':' + start,dailyLimit(env,channel),start+day-now,now);
  });
}

export async function otp(db,req,path,input,ctx,session) {
  const {env,user,hash,local,now} = ctx;
  const {channel,purpose} = input;
  check(['email','sms'].includes(channel) && ['login','bind'].includes(purpose));
  check(loginMethods(env).includes(channel),503,unavailable);
  const bind = purpose === 'bind';
  check(bind === !!user,409,changed);
  if (bind) check(!db.profile(user.id).contacts[channel],409,'此账户已经绑定了这种登录方式。');
  const {address,hint} = destination(channel,input.contact);
  const key = await crypto.subtle.importKey('raw',bytes.encode(env.FOLIO_OTP_SECRET),
    {name:'HMAC',hash:'SHA-256'},false,['sign','verify']);
  const sign = async value => url64(await crypto.subtle.sign('HMAC',key,bytes.encode(value)));
  const [target,fingerprint] = await Promise.all([sign('contact:'+channel+':'+address),sign('folio:login:v1')]);
  // An accidental key replacement must never create duplicate identities for returning readers.
  const pinned = db.one('SELECT fingerprint FROM otp_config WHERE id=1');
  check(!pinned || pinned.fingerprint === fingerprint,503,unavailable);
  const binding = bind ? hash : 'login';
  const payload = (browser,code) => bytes.encode(['otp',target,binding,browser,code].join(':'));
  if (path === 'send-otp') {
    if (bind) check(db.user(hash,now)?.id === user.id,409,changed);
    reserve(db,ctx,channel,target);
    const ticket = random();
    const browser = await digest(ticket);
    const code = await deliver(env,channel,address,ttl,bind);
    const verifier = url64(await crypto.subtle.sign('HMAC',key,payload(browser,code)));
    // Replace the previous challenge only after a successful send.
    db.run('INSERT OR REPLACE INTO otp_challenges(target,browser,binding,verifier,expires) VALUES(?,?,?,?,?)',
      target,browser,binding,verifier,now+ttl*1000);
    return json({hint,expiresIn:ttl,retryAfter:cooldown},200,cookie('otp',ticket,ttl,local,'Strict'));
  }
  check(typeof input.code === 'string' && /^\d{6}$/.test(input.code),400,'请输入 6 位数字验证码。');
  const browser = await digest(readCookie(req,'otp',local));
  const flow = db.one('SELECT * FROM otp_challenges WHERE target=? AND browser=? AND binding=?',target,browser,binding);
  check(flow && flow.expires > now && flow.attempts < maxAttempts,400,stale);
  const valid = await crypto.subtle.verify('HMAC',key,unbase64(flow.verifier),payload(browser,input.code));
  if (!valid) {
    const attempt = db.one('UPDATE otp_challenges SET attempts=attempts+1 WHERE target=? AND browser=? AND attempts<? RETURNING attempts',
      target,browser,maxAttempts);
    check(attempt && attempt.attempts < maxAttempts,400,stale);
    check(false,400,'验证码不正确，请检查后重试。');
  }
  const sid = random();
  const [sidHash,unusedCode] = await Promise.all([digest(sid),digest(random())]);
  const uid = db.atomic(() => {
    const current = Date.now();
    // Recheck and consume inside the transaction, including after concurrent resends or failures.
    check(db.one('DELETE FROM otp_challenges WHERE target=? AND browser=? AND binding=? AND expires>? AND attempts<? RETURNING target',
      target,browser,binding,current,maxAttempts),400,stale);
    const owner = db.one('SELECT uid FROM login_contacts WHERE target=?',target);
    if (bind) {
      check(db.user(hash,current)?.id === user.id,409,changed);
      if (owner || db.one('SELECT 1 FROM login_contacts WHERE uid=? AND channel=?',user.id,channel)) return null;
    }
    const id = bind ? user.id : (owner?.uid || random());
    if (!owner) {
      db.run('INSERT OR IGNORE INTO otp_config VALUES(1,?)',fingerprint);
      check(db.one('SELECT fingerprint FROM otp_config WHERE id=1').fingerprint === fingerprint,503,unavailable);
      if (!bind) db.run('INSERT INTO accounts(id,nickname,code_hash,joined) VALUES(?,?,?,?)',id,readerName(),unusedCode,current);
      db.run('INSERT INTO login_contacts VALUES(?,?,?,?,?)',target,id,channel,hint,current);
    }
    if (!bind) db.session(id,sidHash,current);
    return id;
  });
  check(uid,409,'此登录方式已被绑定，请用原账户登录。');
  const result = {user:db.profile(uid)};
  return bind ? json(result,200,cookie('otp','',0,local,'Strict')) : session(sid,result);
}
