import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,createHash,sign,randomBytes} from 'node:crypto';
import {isoCBOR} from '@simplewebauthn/server/helpers';
import {Client,newStore,env,SITE_ORIGIN} from './util.mjs';
import {publicPart,ticket} from '../scripts/admin-mac.mjs';
import {overview,records} from '../src/reports.js';
import {day} from '../src/utils.js';

const pair=()=>generateKeyPairSync('ec',{namedCurve:'prime256v1'});
function create() {
  const db=newStore(),key=pair().privateKey;
  const config={...env,FOLIO_ADMIN_PUBLIC_KEY:publicPart(key)};
  const client=new Client(db,config);
  const login=()=>client.send('admin/mac',{ticket:ticket(key)});
  return {db,key,config,client,login};
}
test('reader and owner sessions never substitute for each other, and absent configuration fails closed',async()=>{
  const {db,client,config,login}=create();
  assert.equal((await new Client(db).send('admin/overview')).status,503);
  const reader=new Client(db,config);
  await reader.register('Folio 网站管理员');
  for (const path of ['overview','members','orders','downloads']) {
    const result=await reader.send('admin/'+path,path==='overview'?undefined:{});
    assert.equal(result.status,401);
    assert.deepEqual(Object.keys(result.body),['error']);
  }
  assert.equal((await reader.send('admin/begin',{kind:'enrol'})).status,403);
  const auth=await login();
  assert.equal(auth.status,200);
  assert.match(auth.cookie,/^__Host-folio_admin=.+HttpOnly; SameSite=Strict; Max-Age=28800; Secure$/);
  assert.equal((await client.send('session')).body.user,null);
  assert.equal((await client.send('clips')).status,401);
  const board=(await client.send('admin/overview')).body;
  assert.equal(board.people.total,1);assert.deepEqual(board.channels,[]);
  assert.equal(board.series.length,30);
  assert.equal(board.enrolUntil-board.now<=300000 && board.enrolUntil>board.now,true);
  const old=new Map(client.cookies);
  await client.send('admin/logout',{});
  client.cookies=old;
  assert.equal((await client.send('admin/overview')).status,401);
  assert.equal((await reader.send('session')).body.user.nickname,'Folio 网站管理员');
});
test('Mac login proof is short-lived, origin-bound, single-use and pinned to this Mac',async()=>{
  const {db,key,client,config,login}=create();
  const link=ticket(key);
  const auth=(proof,headers)=>client.send('admin/mac',{ticket:proof},headers);
  assert.equal((await auth(link,{Origin:'https://example.org'})).status,403);
  assert.equal((await auth(ticket(pair().privateKey))).status,401);
  assert.equal((await auth(ticket(key,'https://example.org'))).status,401);
  assert.equal((await auth(ticket(key,SITE_ORIGIN,Math.floor(Date.now()/1000)-95))).status,401);
  assert.equal((await auth(ticket(key,SITE_ORIGIN,Math.floor(Date.now()/1000)+25))).status,401);
  assert.equal((await auth('')).status,401);
  const concurrent=await Promise.all([auth(link),auth(link)]);
  assert.deepEqual(concurrent.map(v=>v.status).sort(),[200,401]);
  assert.equal((await client.send('admin/overview')).status,200);
  db.run('UPDATE owner_sessions SET expires=0');
  assert.equal((await client.send('admin/overview')).status,401);
  await login();
  config.FOLIO_ADMIN_PUBLIC_KEY=publicPart(pair().privateKey);
  assert.equal((await client.send('admin/overview')).status,401);
  db.sweep(Date.now()+day);
  assert.equal(db.one('SELECT COUNT(*) AS n FROM owner_tickets').n,0);
});
test('admin passkey binding needs a fresh Mac session and signs in independently',async()=>{
  const {db,client,login,config}=create();
  await login();
  db.run('UPDATE owner_sessions SET can_enrol_until=0');
  assert.equal((await client.send('admin/begin',{kind:'enrol'})).status,403);
  await login();
  const {options:reg}=(await client.send('admin/begin',{kind:'enrol'})).body;
  assert.equal(reg.rp.id,'foliopdfapp.com');
  const {publicKey,privateKey}=pair();
  const {x,y}=publicKey.export({format:'jwk'});
  const cred=randomBytes(32), id=cred.toString('base64url');
  const b64=buf=>Buffer.from(buf).toString('base64url');
  const sha=buf=>createHash('sha256').update(buf).digest();
  const data=(type,challenge)=>Buffer.from(JSON.stringify({type,challenge,origin:SITE_ORIGIN,crossOrigin:false}));
  const pub=isoCBOR.encode(new Map([[1,2],[3,-7],[-1,1],[-2,new Uint8Array(Buffer.from(x,'base64url'))],[-3,new Uint8Array(Buffer.from(y,'base64url'))]]));
  const rp=sha(reg.rp.id);
  const authData=new Uint8Array(Buffer.concat([rp,Buffer.from([69,0,0,0,0]),Buffer.alloc(16),Buffer.from([0,32]),cred,pub]));
  const attestationObject=isoCBOR.encode(new Map([['fmt','none'],['attStmt',new Map()],['authData',authData]]));
  const base={id,rawId:id,type:'public-key',clientExtensionResults:{}};
  const reply={credential:{...base,response:{clientDataJSON:b64(data('webauthn.create',reg.challenge)),attestationObject:b64(attestationObject),transports:['internal']}}};
  assert.equal((await client.send('admin/finish',reply)).status,200);
  assert.equal((await client.send('admin/begin',{kind:'enrol'})).status,403);
  assert.equal((await client.send('admin/finish',reply)).status,401);
  assert.equal(db.one('SELECT COUNT(*) AS n FROM credentials').n,0);
  await client.send('admin/logout',{});
  const second=new Client(db,config);
  const {options}=(await second.send('admin/begin',{kind:'login'})).body;
  const challenge=data('webauthn.get',options.challenge),auth=Buffer.concat([rp,Buffer.from([5,0,0,0,1])]);
  const signature=sign('sha256',Buffer.concat([auth,sha(challenge)]),privateKey);
  const signed={credential:{...base,response:{authenticatorData:b64(auth),clientDataJSON:b64(challenge),signature:b64(signature),userHandle:reg.user.id}}};
  assert.equal((await second.send('admin/finish',signed)).status,200);
  assert.equal((await second.send('admin/overview')).body.hasPasskey,true);
  assert.equal((await second.send('admin/finish',signed)).status,401);
  assert.equal((await second.send('session')).body.user,null);
  config.FOLIO_ADMIN_PUBLIC_KEY=publicPart(pair().privateKey);
  assert.equal((await second.send('admin/begin',{kind:'login'})).status,401);
});
test('payments counted once on confirmation in China time, active mix, expiry, renewal and no fabricated history',()=>{
  const now=Date.parse('2027-01-01T00:01:00+08:00'),db=newStore();
  assert.deepEqual({...overview(db,now,env).renewal},{due:0,renewed:0});
  for (const [id,when] of [['a',now-50*day],['b',now-32*day],['c',now-29*day],['d',now-120000],['e',now]]) {
    db.run('INSERT INTO accounts VALUES(?,?,?,?,0)',id.repeat(32),'读者'+id,id,when);
  }
  function settle(id,at,term='month',channel='wechat'){
    const cents=term==='year'?9900:990;
    const o=db.openOrder(id.repeat(32),channel,term,cents,at-60000);
    const paid={id:o.id,cents,channel,transaction:'ts-'+o.id};
    db.settle(paid,at); db.settle(paid,at+8000);
  }
  settle('a',now-49*day);
  settle('a',now-120000,'year','alipay');
  settle('b',now-31*day-1000);
  settle('c',now-29*day);
  settle('d',now-1000);
  db.openOrder('e'.repeat(32),'wechat','year',9900,now-1000);
  db.openOrder('e'.repeat(32),'alipay','year',9900,now-day);
  const {people,renewal,money,series}=overview(db,now,env);
  assert.deepEqual(people,{total:5,today:1,month:1,active:3,soon:1,paid:4,repeat:1,monthly:2,annual:1});
  assert.deepEqual({...renewal},{due:2,renewed:1});
  assert.deepEqual({...money},{orders:5,allCents:13860,dayCents:990,dayOrders:1,monthCents:990,monthOrders:1,wechatCents:3960,alipayCents:9900});
  assert.equal(series.at(-1).cents,990);assert.equal(series.at(-2).cents,9900);
  assert.equal(series[0].joined,1);assert.equal(series[0].cents,990);
  for(const [status,total] of Object.entries({free:1,soon:1,active:3,lapsed:1,year:1,month:2,repeat:1,paid:4,all:5})){
    assert.equal(records(db,'members',{status},now).total,total,status);
  }
  for(const [status,total] of Object.entries({paid:5,pending:1,expired:1,all:7})){
    assert.equal(records(db,'orders',{status},now).total,total,status);
  }
  assert.equal(records(db,'orders',{status:'paid',channel:'alipay',term:'year'},now).total,1);
  assert.equal(records(db,'orders',{status:'paid',range:'today'},now).paidCents,990);
  assert.equal(records(db,'orders',{status:'paid',range:'month'},now).total,1);
  assert.equal(records(db,'orders',{range:'today'},now).paidCents,0);
  assert.equal(records(db,'orders',{status:'paid',range:'thirty'},now).paidCents,11880);
  assert.equal(records(db,'orders',{member:'aaaaaaaaaa'},now).total,2);
  assert.equal(records(db,'orders',{search:'读者b'},now).total,1);
});
test('literal list search, bounded pagination and private fields never returned',async()=>{
  const {db,client,login}=create();
  await login();
  for(let i=0;i<25;i++){
    const id='customer-'+String.fromCharCode(65+i)+'-private-suffix';
    db.run('INSERT INTO accounts VALUES(?,?,?,?,0)',id,i===24?'100%':'读者'+i,'secret-hash'+i,i);
    db.openOrder(id,'wechat','month',990,Date.now());
  }
  db.saveClip('customer-A-private-suffix',{title:'private-title',content:'private-content'},Date.now());
  const members=await client.send('admin/members',{});
  assert.equal(members.body.total,25);assert.equal(members.body.rows.length,20);
  assert.equal((await client.send('admin/members',{page:2})).body.rows.length,5);
  assert.equal((await client.send('admin/members',{search:'%'})).body.total,1);
  assert.equal((await client.send('admin/orders',{status:'unknown'})).status,400);
  assert.equal((await client.send('admin/orders',{range:'unknown'})).status,400);
  assert.equal((await client.send('admin/members',{page:0})).status,400);
  assert.equal((await client.send('admin/orders',{page:98})).body.page,2);
  for(const [path,body] of [['overview',undefined],['members',{}],['orders',{}],['downloads',{}],['downloads',{view:'events'}]]){
    const response=await client.send('admin/'+path,body);
    assert.equal(response.status,200);
    assert.doesNotMatch(JSON.stringify(response.body),/private-|code_hash|transaction_id|secret-hash|credentials|public_key/);
  }
})
