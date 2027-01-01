import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {macDownload,macFile,macVersion} from '../src/mac-download.js';
import {day,beijingDay,downloadStart} from '../src/utils.js';
import {overview,records} from '../src/reports.js';
import {Client,newStore,env,SITE_ORIGIN} from './util.mjs';

async function fixture() {
  const db=newStore(),reader=new Client(db);
  await reader.register('小舟');
  const session='__Host-folio_session='+reader.cookies.get('__Host-folio_session');
  let assets=0;
  const service={
    ASSETS:{async fetch(req){
      assets++;
      assert.equal(req.url,SITE_ORIGIN+'/downloads/'+macFile);
      assert.equal(req.headers.has('cookie'),false);
      const range=req.headers.get('range');
      if(range==='bytes=90-')return new Response(null,{status:416});
      const partial=range==='bytes=2-'||range==='bytes=0-';
      const start=range==='bytes=2-'?2:0;
      return new Response(req.method==='HEAD'?null:'ZIP!'.slice(start),{
        status:partial?206:200,
        headers:partial?{'Content-Range':'bytes '+start+'-3/4'}:{'Cache-Control':'public, max-age=900'}
      });
    }},
    LEDGER:{getByName:()=>({permitMacDownload:(hash,started)=>db.permitMacDownload(hash,macVersion,started,Date.now())})}
  };
  async function get(headers={},method='GET') {
    // Client-supplied identity hints must not influence the recorded owner.
    return macDownload(new Request(SITE_ORIGIN+'/downloads/'+macFile+'?member=someone-else',
      {method,headers:{cookie:session,...headers}}),service,false);
  }
  return {db,reader,get,session,service,assets:()=>assets,count:()=>db.one('SELECT COUNT(*) AS n FROM mac_downloads').n};
}

test('download requires a valid reader session, redirects to login, and never depends on a paid plan',async()=>{
  const {db,reader,get,count,assets,session}=await fixture();
  for(const cookie of ['',session.replace('_session=','_admin='),'__Host-folio_session=invalid']){
    const r=await get({cookie});
    assert.equal(r.status,303);
    assert.equal(r.headers.get('location'),SITE_ORIGIN+'/#download');
    assert.equal(r.headers.get('cache-control'),'private, no-store');
    assert.equal(r.body,null);
  }
  assert.equal((await get({cookie:''},'HEAD')).status,401);
  assert.equal(assets(),0);
  const zip=await get({'Sec-Fetch-Site':'same-origin','Sec-Fetch-Dest':'document'});
  assert.equal(zip.status,200);assert.equal(await zip.text(),'ZIP!');
  assert.equal(zip.headers.get('cache-control'),'private, no-store');
  assert.equal(zip.headers.get('content-disposition'),'attachment; filename="'+macFile+'"');
  assert.equal(zip.headers.get('content-type'),'application/zip');
  const who=db.one('SELECT id,nickname FROM accounts');
  assert.deepEqual({...db.one('SELECT uid,version FROM mac_downloads')},{uid:who.id,version:macVersion});
  assert.deepEqual(db.many('PRAGMA table_info(mac_downloads)').map(r=>r.name),['id','uid','version','started']);
  await reader.send('auth/logout',{});
  assert.equal((await get()).status,303);assert.equal(count(),1);
});

test('only first transfers count, not HEAD, speculative loads, resumes, unavailable files or expired logins',async()=>{
  const {db,get,count,service}=await fixture();
  assert.equal((await get({},'HEAD')).status,200);
  for(const key of ['Purpose','Sec-Purpose','X-Moz'])assert.equal((await get({[key]:'prefetch;prerender'})).status,204);
  assert.equal((await get({'Sec-Fetch-Site':'cross-site'})).status,303);
  assert.equal((await get({'Sec-Fetch-Dest':'image'})).status,303);
  assert.equal((await get({Range:'bytes=2-'})).status,206);
  const sliced=await get({Range:'bytes=2-9'});
  assert.equal(sliced.status,206);
  assert.equal(sliced.headers.get('content-range'),'bytes 2-3/4');
  assert.equal(await sliced.text(),'P!');
  assert.equal(await (await get({Range:'bytes=-2'})).text(),'P!');
  assert.equal((await get({Range:'bytes=0-0'})).status,206);
  assert.equal((await get({Range:'bytes=8-'})).headers.get('content-range'),'bytes */4');
  assert.equal((await get({Range:'bytes=2-3','If-Range':'"old"'})).status,200);
  assert.equal((await get({Range:'bytes=90-'})).status,416);
  const normal=service.ASSETS.fetch;
  for(const status of [302,404,500]){
    service.ASSETS.fetch=async()=>new Response(null,{status});
    const r=await get();
    assert.equal(r.status,503);assert.equal(r.headers.has('location'),false);
  }
  service.ASSETS.fetch=normal;
  assert.equal(count(),0);
  assert.equal((await get({Range:'bytes=0-'})).status,206);
  await Promise.all([get(),get()]);assert.equal(count(),3);
  db.run('UPDATE sessions SET expires=0');
  assert.equal((await get()).status,303);
  assert.equal(count(),3);
  service.LEDGER.getByName=()=>{throw Error('database offline');};
  const r=await get();assert.equal(r.status,503);assert.doesNotMatch(await r.text(),/ZIP!|offline/);
});

test('download reports distinguish same-name accounts, display the right version and respect Beijing date windows',()=>{
  const db=newStore(),now=Date.parse('2027-01-01T00:05:00+08:00'),today=beijingDay(now);
  const a='aaaaaaaaaa-private-a',b='bbbbbbbbbb-private-b';
  for(const id of [a,b])db.run('INSERT INTO accounts VALUES(?,?,?,?,?)',id,'小舟','code-'+id,now-180*day,id===a?now+day:0);
  const add=(uid,version,ts)=>db.run('INSERT INTO mac_downloads(uid,version,started) VALUES(?,?,?)',uid,version,ts);
  add(a,'1.2',now);add(a,'1.0',today-1);add(a,'1.1',today);add(b,'1.2',today+1);
  add(b,'0.8',downloadStart(now));add(b,'0.7',downloadStart(now)-1);
  const list=(f={})=>records(db,'downloads',f,now);
  const full=list();
  assert.equal(full.total,2);assert.equal(full.accounts,2);assert.equal(full.requests,5);
  assert.deepEqual({...full.rows[0]},{member:a.slice(0,10),nickname:'小舟',until:now+day,version:'1.2',first:today-1,last:now,requests:3});
  assert.equal(list({range:'month'}).requests,3);assert.equal(list({range:'week'}).requests,4);
  assert.equal(list({range:'today',search:'小舟'}).accounts,2);
  assert.equal(list({search:'aaaa'}).requests,3);
  assert.equal(list({search:'%'}).total,0);
  assert.equal(list({view:'events',member:a.slice(0,10),range:'today'}).total,2);
  assert.deepEqual(list({view:'events'}).rows.map(r=>r.version),['1.2','1.2','1.1','1.0','0.8']);
  assert.doesNotMatch(JSON.stringify(list({view:'events'})),/private|code-|uid|session/);
  assert.throws(()=>list({view:'wrong'}));assert.throws(()=>list({range:'wrong'}));assert.throws(()=>list({member:'bad'}));
  const {downloads,series}=overview(db,now,env);
  assert.deepEqual({...downloads},{today:3,accounts:2});
  assert.equal(series.at(-1).downloads,3);assert.equal(series.at(-2).downloads,1);
  const members=records(db,'members',{member:b.slice(0,10),status:'downloaded'},now);
  assert.equal(members.total,1);assert.equal(members.rows[0].macCount,2);assert.equal(members.rows[0].lastDownload,today+1);
  db.sweep(now);
  assert.equal(db.one('SELECT COUNT(*) n FROM mac_downloads').n,5);
  db.sweep(now+90*day);
  assert.equal(db.one('SELECT COUNT(*) n FROM mac_downloads').n,0);
  assert.equal(db.one('SELECT COUNT(*) n FROM accounts').n,2);
});

test('pagination keeps repeated downloads on one account and shows each start in the event list',()=>{
  const db=newStore(),now=Date.now();
  for(let i=0;i<23;i++){
    const id='mac-'+String(i).padStart(6,'0')+'-private';
    db.run('INSERT INTO accounts VALUES(?,?,?,?,0)',id,'账户'+i,id,now-day);
    for(let n=0;n<2;n++)db.run('INSERT INTO mac_downloads (uid,version,started) VALUES(?,?,?)',id,'1.2',now);
  }
  const page=f=>records(db,'downloads',f,now);
  assert.equal(page({page:2}).rows.length,3);assert.equal(page({page:2}).requests,46);
  assert.equal(page({page:50,view:'events'}).rows.length,6);
  assert.equal(page({view:'events'}).total,46);
  assert.equal(page({page:2}).rows.some(row=>page({}).rows.some(a=>a.member===row.member)),false);
});

test('both Mac download controls go through the protected route with no public release link or fallback',()=>{
  const home=readFileSync('public/index.html','utf8');
  assert.equal(home.split('href="/downloads/'+macFile+'" data-mac').length-1,2);
  assert.doesNotMatch(home,/github\.com\/[^" ]+\/releases|从 GitHub 下载|无需登录|无需注册|直接下载/);
  assert.match(home,/近 90 天/);
  assert.doesNotMatch(readFileSync('src/worker.js','utf8'),/github\.com/);
});
