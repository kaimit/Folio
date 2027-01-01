import {generateRegistrationOptions, generateAuthenticationOptions, verifyRegistrationResponse,
  verifyAuthenticationResponse} from '@simplewebauthn/server';
import {bytes, base64, unbase64, url64, random, readerName, digest, text, check, cookie, readCookie, json, Problem} from './utils.js';
import {otp} from './otp.js';

const sessionTTL = 30 * 86400;
const loginCode = () => 'folio_' + random(24);
export async function sessionUser(db, req, local, now) {
  const sid = readCookie(req, 'session', local);
  const hash = sid && sid.length === 32 ? await digest(sid) : '';
  return {hash,user:db.user(hash,now)};
}

export async function auth(db, req, path, input, ctx) {
  const {local, origin, now, hash, user, address} = ctx;
  const rpID = new URL(origin).hostname;
  const session = (sid,data) => json(data,200,cookie('session',sid,sessionTTL,local));
  const create = async (uid, nickname, credential) => {
    const code = loginCode(), sid = random();
    const [key,sidHash] = await Promise.all([digest(code),digest(sid)]);
    db.atomic(() => {
      db.run('INSERT INTO accounts(id,nickname,code_hash,joined) VALUES(?,?,?,?)',uid,nickname,key,now);
      if (credential) saveKey(uid, credential);
      db.session(uid,sidHash,now);
    });
    return session(sid,{...(credential ? {} : {code}), user:db.profile(uid)});
  };
  function saveKey(uid, cred) {
    check(!db.one('SELECT 1 FROM credentials WHERE id=?',cred.id),409,'此通行密钥已经注册。');
    db.run('INSERT INTO credentials VALUES(?,?,?,?)',cred.id,uid,base64(cred.publicKey),cred.counter);
  }
  if (path === 'logout') {
    if (hash) db.run('DELETE FROM sessions WHERE hash=?',hash);
    return json({ok:true},200,cookie('session','',0,local));
  }
  db.limit('auth:' + address, 40, 10*60000, now);
  if (path === 'send-otp' || path === 'verify-otp') return otp(db,req,path,input,ctx,session);
  if (path === 'nickname') {
    check(user,401,'请先登录。');
    db.run('UPDATE accounts SET nickname=? WHERE id=?',text(input.name,32,'昵称',true),user.id);
    return json({user:db.profile(user.id)});
  }
  if (path === 'register-code') {
    check(!user,409,'已有登录的账户。');
    db.limit('join:' + address,8,3600000,now);
    return create(random(),text(input.name,32,'昵称',true));
  }
  if (path === 'login-code') {
    check(!user,409,'已有登录的账户。');
    db.limit('code:' + address,10,10*60000,now);
    const code = text(input.code,64,'登录码',true);
    const key = await digest(code), sid = random(), sidHash = await digest(sid);
    const found = db.one('SELECT id FROM accounts WHERE code_hash=?',key);
    check(found,401,'登录码无效，请检查是否复制完整。');
    db.session(found.id,sidHash,now);
    return session(sid,{user:db.profile(found.id)});
  }
  if (path === 'rotate-code') {
    check(user,401,'请先登录。');
    const code = loginCode(), key = await digest(code);
    check(db.user(hash,now),401);
    db.atomic(() => {
      db.run('UPDATE accounts SET code_hash=? WHERE id=?',key,user.id);
      db.run('DELETE FROM sessions WHERE uid=? AND hash<>?',user.id,hash);
    });
    return json({code});
  }
  if (path === 'begin') {
    const kind = input.kind;
    check(['register','login','attach'].includes(kind));
    check(kind === 'attach' ? !!user : !user,409,'登录状态有变化，请刷新页面。');
    if (kind === 'register') db.limit('join:' + address,8,3600000,now);
    if (kind === 'attach') check(!db.profile(user.id).hasPasskey,409,'已经绑定了通行密钥。');
    const uid = kind === 'register' ? random() : (user?.id || null);
    const name = kind === 'register' ? (input.name === undefined ? readerName() : text(input.name,32,'昵称',true)) : (user?.nickname || null);
    const options = kind === 'login'
      ? await generateAuthenticationOptions({rpID, userVerification:'required',timeout:120000})
      : await generateRegistrationOptions({
          rpID, rpName:'Folio', userID:bytes.encode(uid), userDisplayName:name, userName:name + ' · ' + uid.slice(0,6),
          timeout:120000,attestationType:'none',supportedAlgorithmIDs:[-7,-257],
          authenticatorSelection:{residentKey:'required',requireResidentKey:true,userVerification:'required'}
        });
    const ticket = random();
    db.run('INSERT INTO challenges VALUES(?,?,?,?,?,?)',await digest(ticket),kind,options.challenge,uid,name,now + 180000);
    return json({options},200,cookie('flow',ticket,180,local));
  }
  if (path === 'finish') {
    const key = await digest(readCookie(req,'flow',local));
    const flow = db.one('DELETE FROM challenges WHERE hash=? RETURNING *',key);
    check(flow && flow.expires > now && input.credential?.id,400,'验证已过期，请重试。');
    const common = {response:input.credential, expectedOrigin:origin, expectedRPID:rpID,
      expectedChallenge:flow.value, requireUserVerification:true};
    if (flow.kind === 'login') {
      check(!user,409);
      const c = db.one('SELECT * FROM credentials WHERE id=?',text(input.credential.id,1500,'通行密钥',true));
      check(c && input.credential.response?.userHandle === url64(bytes.encode(c.uid)),401,'未找到匹配的通行密钥。');
      const result = await verifyAuthenticationResponse({...common,credential:{id:c.id,publicKey:unbase64(c.public_key),counter:c.counter}})
        .catch(() => null);
      check(result?.verified,401,'通行密钥验证失败。');
      const sid = random(), sidHash = await digest(sid);
      db.atomic(() => {
        check(db.one('UPDATE credentials SET counter=? WHERE id=? AND counter=? RETURNING id',
          result.authenticationInfo.newCounter,c.id,c.counter),409,'请重新验证。');
        db.session(c.uid,sidHash,now);
      });
      return session(sid,{user:db.profile(c.uid)});
    }
    const result = await verifyRegistrationResponse({...common,supportedAlgorithmIDs:[-7,-257]}).catch(() => null);
    check(result?.verified && result.registrationInfo?.credential,401,'通行密钥绑定失败，请重新验证。');
    if (flow.kind === 'attach') {
      check(user && user.id === flow.uid && db.user(hash,now) && !db.profile(user.id).hasPasskey,409,'登录状态有变化，请刷新页面。');
      saveKey(user.id,result.registrationInfo.credential);
      return json({user:db.profile(user.id)});
    }
    check(!user && flow.kind === 'register',409);
    return create(flow.uid,flow.nickname,result.registrationInfo.credential);
  }
  throw new Problem(404,'找不到该操作。');
}
