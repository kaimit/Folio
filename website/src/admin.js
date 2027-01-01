import {
  generateAuthenticationOptions, generateRegistrationOptions,
  verifyAuthenticationResponse, verifyRegistrationResponse
} from '@simplewebauthn/server';
import {base64, bytes, check, cookie, digest, hour, json, Problem, random, readCookie, unbase64, url64} from './utils.js';
import {overview, records} from './reports.js';

// Owner identity is pinned to an out-of-band public key, never a customer's name or login.
const lifetime = 8 * hour;
const expired = '管理登录已失效，请重新登录。';
const invalid = '临时凭据无效或已过期，请在原来的 Mac 上重新打开后台。';

async function verifyTicket(proof, origin, spki, now) {
  check(typeof proof === 'string' && /^v1\.\d{10}\.[\w-]{32}\.[\w-]{86}$/.test(proof),401,invalid);
  const [version,stamp,nonce,signature] = proof.split('.');
  const created = Number(stamp)*1000;
  check(created <= now+15000 && now < created+90000,401,invalid);
  const key = await crypto.subtle.importKey('spki',unbase64(spki),{name:'ECDSA',namedCurve:'P-256'},false,['verify']);
  const message = bytes.encode(['Folio admin',origin,[version,stamp,nonce].join('.')].join('\n'));
  const ok = await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},key,unbase64(signature),message);
  check(ok,401,invalid);
  return {nonce,expires:created+90000};
}

export async function admin(db,req,env,action,input,{origin,local,address,now}) {
  const post = req.method === 'POST';
  const spki = env.FOLIO_ADMIN_PUBLIC_KEY;
  check(typeof spki === 'string' && /^[\w-]{122}$/.test(spki),503,'此站点尚未配置管理员。');
  const owner = await digest(origin + '|' + spki);
  const rpID = new URL(origin).hostname;
  const sid = readCookie(req,'admin',local);
  const hash = /^[\w-]{32}$/.test(sid) ? await digest(sid) : '';
  const session = () => hash && db.one('SELECT expires,can_enrol_until FROM owner_sessions WHERE hash=? AND owner=? AND expires>?',hash,owner,Date.now());
  const passkey = () => db.one('SELECT id,public_key,counter FROM owner_keys WHERE owner=?',owner);
  const adminCookie = (value,seconds) => cookie('admin',value,seconds,local,'Strict');

  async function issue(proof,commit) {
    const raw = random(), id = await digest(raw);
    db.atomic(() => {
      commit();
      if (hash) db.run('DELETE FROM owner_sessions WHERE hash=? AND owner=?',hash,owner);
      db.run('INSERT INTO owner_sessions VALUES(?,?,?,?)',id,owner,now+lifetime,proof ? now+300000 : 0);
      db.run('DELETE FROM owner_sessions WHERE hash IN (SELECT hash FROM owner_sessions WHERE owner=? ORDER BY expires DESC,rowid DESC LIMIT -1 OFFSET 8)',owner);
    });
    return json({ok:true},200,adminCookie(raw,lifetime/1000));
  }

  if (post && action === 'logout') {
    if (hash) db.run('DELETE FROM owner_sessions WHERE hash=? AND owner=?',hash,owner);
    return json({ok:true},200,adminCookie('',0));
  }
  if (post && ['mac','begin','finish'].includes(action)) db.limit('admin:login:'+address,24,600000,now);
  if (post && action === 'mac') {
    const token = await verifyTicket(input.ticket,origin,spki,now);
    return issue(true,()=>{
      check(db.one('INSERT OR IGNORE INTO owner_tickets VALUES(?,?) RETURNING nonce',token.nonce,token.expires),401,invalid);
    });
  }

  // Only a fresh sign-in from the enrolled Mac may bind a passkey. Reader credentials
  // and challenges are in separate tables and never confer owner permissions.
  const canEnrol = () => session()?.can_enrol_until > Date.now() && !passkey();
  if (post && action === 'begin') {
    check(['enrol','login'].includes(input.kind));
    const enrol = input.kind === 'enrol';
    if (enrol) check(canEnrol(),403,'请从原来的 Mac 打开后台后在 5 分钟内绑定。');
    else check(passkey(),401,'请先用 Mac 上的启动文件登录，在账户菜单中绑定通行密钥。');
    const options = enrol ? await generateRegistrationOptions({
      rpID,rpName:'Folio',userID:bytes.encode(owner),userName:'Folio 网站管理员',userDisplayName:'Folio 网站管理员',
      attestationType:'none',timeout:120000,supportedAlgorithmIDs:[-7,-257],
      authenticatorSelection:{residentKey:'required',requireResidentKey:true,userVerification:'required'}
    }) : await generateAuthenticationOptions({rpID,timeout:120000,userVerification:'required'});
    const flow = random();
    db.run('INSERT INTO owner_flows VALUES(?,?,?,?,?)',await digest(flow),owner,options.challenge,enrol ? hash : null,now+180000);
    return json({options},200,cookie('admin_flow',flow,180,local,'Strict'));
  }
  if (post && action === 'finish') {
    const token = await digest(readCookie(req,'admin_flow',local));
    const flow = db.one('DELETE FROM owner_flows WHERE hash=? AND owner=? RETURNING *',token,owner);
    const response = input.credential;
    check(flow && flow.expires>now && typeof response?.id === 'string' && response.id.length<1500,401,expired);
    const verification = {response,expectedOrigin:origin,expectedRPID:rpID,expectedChallenge:flow.challenge,requireUserVerification:true};
    if (flow.enrol_session) {
      check(flow.enrol_session===hash && canEnrol(),403,expired);
      const registration = await verifyRegistrationResponse({...verification,supportedAlgorithmIDs:[-7,-257]}).catch(()=>null);
      const key = registration?.registrationInfo?.credential;
      check(registration?.verified && key && canEnrol(),401,'绑定失败，请重新验证。');
      check(!db.one('SELECT 1 FROM credentials WHERE id=?',key.id),409);
      db.run('INSERT INTO owner_keys VALUES(?,?,?,?)',owner,key.id,base64(key.publicKey),key.counter);
      return json({ok:true});
    }
    const saved = passkey();
    check(saved && response.id===saved.id && response.response?.userHandle===url64(bytes.encode(owner)),401,'请选择管理员通行密钥。');
    const verified = await verifyAuthenticationResponse({...verification,credential:{
      id:saved.id,publicKey:unbase64(saved.public_key),counter:saved.counter
    }}).catch(()=>null);
    check(verified?.verified,401,'通行密钥验证失败。');
    return issue(false,()=>{
      check(db.one('UPDATE owner_keys SET counter=? WHERE owner=? AND id=? AND counter=? RETURNING id',
        verified.authenticationInfo.newCounter,owner,saved.id,saved.counter),409,'请重新登录。');
    });
  }

  const current = session();
  check(current,401,expired);
  if (!post && action === 'overview') {
    return json({...overview(db,now,env),expires:current.expires,hasPasskey:!!passkey(),enrolUntil:current.can_enrol_until});
  }
  if (post && ['members','orders','downloads'].includes(action)) {
    db.limit('admin:lists:'+hash,100,60000,now);
    return json(records(db,action,input,now));
  }
  throw new Problem(404,'找不到页面。');
}
