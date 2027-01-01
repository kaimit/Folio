import test from 'node:test';
import assert from 'node:assert/strict';
import {Response} from 'miniflare';
import {localWorker} from './otp-worker.mjs';
import {macFile} from '../src/mac-download.js';
import {generateKeyPairSync} from 'node:crypto';
import {publicPart,ticket} from '../scripts/admin-mac.mjs';

test('guest homepage carries only public settings and never reuses them for signed-in visitors',async t=>{
  const html='<!doctype html><html lang="zh-CN"><body>Folio</body></html>';
  const site='https://folio.example.test';
  const mf=await localWorker({
    bindings:{OTP_SMS_DAILY_LIMIT:'0'},
    assets:req=>{
      if (req.headers.has('if-none-match') || req.headers.has('if-modified-since')) {
        return new Response(null,{status:304});
      }
      return new Response(req.method==='HEAD'?null:html,{headers:{
        'Content-Type':'text/html; charset=utf-8','ETag':'"old"','Last-Modified':'Tue, 01 Dec 2026 10:00:00 GMT',
        'Content-Security-Policy':"default-src 'self'",'Cache-Control':'public, max-age=60'
      }});
    },onMessage:()=>assert.fail('The homepage should not send messages')
  });
  t.after(()=>mf.dispose());
  const expected={user:null,loginMethods:['email'],plans:[{id:'month',cents:990},{id:'year',cents:9900}],channels:[],notes:true};
  assert.deepEqual(await (await mf.dispatchFetch(site+'/api/session')).json(),expected);
  const getHome=async (path,headers,method='GET')=>{
    const r=await mf.dispatchFetch(site+path,{headers,method});
    assert.equal(r.status,200);
    assert.equal(r.headers.get('cache-control'),'private, no-store');
    assert.equal(r.headers.get('content-security-policy'),"default-src 'self'");
    assert.equal(r.headers.has('etag')||r.headers.has('last-modified'),false);
    return r.text();
  };
  const guest=await getHome('/',{'If-None-Match':'"old"','If-Modified-Since':'Tue, 01 Dec 2026 10:00:00 GMT'});
  const attr=guest.match(/ data-folio-guest="([^"]+)"/);
  assert.ok(attr);
  assert.deepEqual(JSON.parse(atob(attr[1])),expected);
  assert.equal(guest.replace(attr[0],''),html);
  assert.equal(await getHome('/index.html',{cookie:'__Host-folio_otp=pending'}),guest);
  assert.equal(await getHome('/',{cookie:'__Host-folio_session=example'}),html);
  assert.equal(await getHome('/index.html',{cookie:'folio_session=local'}),html);
  assert.equal(await getHome('/',{},'HEAD'),'');
});

test('workerd uses both simulated transports, resolves mixed credentials and preserves the download gate',async t=>{
  const out=[];
  const adminKey=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey;
  const mf=await localWorker({assets:()=>new Response('simulated-zip'),onMessage:msg=>out.push(msg),
    bindings:{FOLIO_ADMIN_PUBLIC_KEY:publicPart(adminKey)}});
  t.after(()=>mf.dispose());
  const site='https://folio.example.test';
  const jar=new Map();
  const cookies=()=>[...jar.values()].join('; ');
  async function api(path,body,status=200){
    const r=await mf.dispatchFetch(site+'/api/'+path,{method:body?'POST':'GET',headers:{
      Origin:site,Cookie:cookies(),'X-Folio-Request':'1','Content-Type':'application/json'},
      body:body?JSON.stringify(body):undefined});
    assert.equal(r.status,status,path);
    const token=r.headers.get('set-cookie')?.split(';')[0];
    if(token) jar.set(token.split('=')[0],token);
    return r.json();
  }
  const download=()=>mf.dispatchFetch(site+'/downloads/'+macFile,{method:'GET',headers:{cookie:cookies()},redirect:'manual'});
  const session=await api('session');
  assert.deepEqual(session.loginMethods,['email','sms']);
  assert.equal((await download()).status,303);
  const email={purpose:'login',channel:'email',contact:'Workerd@example.test'};
  assert.equal((await api('auth/send-otp',email)).hint,'wo***@example.test');
  assert.equal(out[0].channel,'email');
  assert.match(out[0].req.headers.get('user-agent'),/^Folio\/\d+\.\d+/);
  const login=await api('auth/verify-otp',{...email,code:out[0].code});
  assert.equal(login.code,undefined);
  const profile=await api('session');
  assert.deepEqual(profile.loginMethods,session.loginMethods);
  assert.equal(profile.user.contacts.email,'wo***@example.test');
  assert.equal(await (await download()).text(),'simulated-zip');
  const phone={purpose:'bind',channel:'sms',contact:'13800001111'};
  assert.equal((await api('auth/send-otp',phone)).hint,'138****1111');
  assert.equal(out[1].channel,'sms');
  const bound=await api('auth/verify-otp',{...phone,code:out[1].code});
  assert.equal(bound.user.nickname,profile.user.nickname);
  assert.deepEqual(bound.user.contacts,{email:'wo***@example.test',sms:'138****1111'});
  await api('admin/overview',undefined,401);
  await api('admin/mac',{ticket:ticket(adminKey,site)});
  const downloads=await api('admin/downloads',{});
  assert.equal(downloads.rows[0].nickname,profile.user.nickname);
  assert.doesNotMatch(JSON.stringify(downloads),/example\.test|138\*|13800001111|contacts/i);
  await api('auth/logout',{});
  assert.equal((await download()).status,303);
  const next={purpose:'login',channel:'sms',contact:'+86 139 0000 2222'};
  await api('auth/send-otp',next);
  const account=await api('auth/verify-otp',{...next,code:out[2].code});
  assert.equal(account.user.contacts.sms,'139****2222');
  assert.equal(account.user.contacts.email,undefined);
  assert.match(account.user.nickname,/^读者 [0-9]{5}$/);
});
