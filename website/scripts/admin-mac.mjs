// First-party Mac sign-in. No member data, durable login code or payment material in the launcher.
import {createPrivateKey,createPublicKey,generateKeyPairSync,randomBytes,sign} from 'node:crypto';
import {homedir} from 'node:os';
import {constants,closeSync,fstatSync,lstatSync,mkdirSync,openSync,readFileSync,writeFileSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {execFileSync} from 'node:child_process';

const site='https://foliopdfapp.com';
const folder=join(homedir(),'Library','Application Support','Folio','Admin');
const keyfile=join(folder,'owner-p256.pem');
const stamp=()=>Math.floor(Date.now()/1000);

export function ticket(key,origin=site,at=stamp()) {
  const header=['v1',at,randomBytes(24).toString('base64url')].join('.');
  const bytes=Buffer.from(['Folio admin',origin,header].join('\n'));
  return header+'.'+sign('sha256',bytes,{key,dsaEncoding:'ieee-p1363'}).toString('base64url');
}
export function publicPart(key) {
  return createPublicKey(key).export({format:'der',type:'spki'}).toString('base64url');
}
function assertPrivate(info) {
  if(info.uid!==process.getuid() || (info.mode&0o077)!==0) throw Error('Unsafe permissions');
}
function owner(init) {
  if(init) mkdirSync(folder,{mode:0o700,recursive:true});
  const dir=lstatSync(folder);
  if(!dir.isDirectory()) throw Error('Invalid directory');
  assertPrivate(dir);
  if(init) {
    const pair=generateKeyPairSync('ec',{namedCurve:'prime256v1'});
    const pem=pair.privateKey.export({type:'pkcs8',format:'pem'});
    writeFileSync(keyfile,pem,{flag:'wx',mode:0o600});
  }
  const fd=openSync(keyfile,constants.O_RDONLY|constants.O_NOFOLLOW);
  try {
    const info=fstatSync(fd);
    assertPrivate(info);
    if(!info.isFile() || info.nlink!==1 || info.size>4096) throw Error('Invalid key file');
    return createPrivateKey(readFileSync(fd));
  } finally {closeSync(fd);}
}

async function verifyLive(key) {
  // Exercise the actual dashboard and invalidate this disposable session without
  // ever logging cookies, ticket, names, order details or account identifiers.
  const api=site+'/api/admin/';
  const headers={Origin:site,'X-Folio-Request':'1','Content-Type':'application/json'};
  const request=async(path,body,cookie)=>{
    const r=await fetch(api+path,{redirect:'error',signal:AbortSignal.timeout(14000),
      headers:cookie?{...headers,Cookie:cookie}:headers,
      method:body?'POST':'GET',body:body?JSON.stringify(body):undefined});
    if(!r.ok) throw Error('HTTP '+r.status);
    return r;
  };
  const res=await request('mac',{ticket:ticket(key)});
  const cookie=res.headers.get('set-cookie')?.split(';')[0];
  if(!cookie?.startsWith('__Host-folio_admin='))throw Error('No admin session');
  try {
    const data=await (await request('overview',null,cookie)).json();
    if(data.series.length!==30 || !Number.isSafeInteger(data.people.total)||!Number.isSafeInteger(data.money.allCents)) throw Error('Summary unavailable');
    if(!Number.isSafeInteger(data.downloads.today)||!Number.isSafeInteger(data.downloads.accounts))throw Error('Download summary unavailable');
    for(const section of ['members','orders','downloads']){
      const page=await (await request(section,{page:1},cookie)).json();
      if(!Array.isArray(page.rows)||page.rows.length>20)throw Error('Page unavailable');
      if(section==='downloads'){
        const events=await (await request(section,{view:'events'},cookie)).json();
        if(page.total!==page.accounts||events.total!==events.requests||!Array.isArray(events.rows))throw Error('Download history unavailable');
      }
    }
    console.log('管理员登录、概览、用户、订单、下载账户汇总及逐次记录正常。收款渠道数为 '+data.channels.length+'。');
  } finally {await request('logout',{},cookie);}
  const denied=await fetch(api+'overview',{headers:{Cookie:cookie},redirect:'error',signal:AbortSignal.timeout(14000)});
  if(denied.status!==401)throw Error('Logout failed');
  console.log('验证用会话已退出。');
}

if(process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  const option=process.argv[2]||'open';
  try {
    if(!['open','init','public','verify'].includes(option))throw Error('Unknown option');
    const key=owner(option==='init');
    if(option==='init'||option==='public') {
      // This is the public verification key only. The private half never leaves this Mac.
      console.log(JSON.stringify({FOLIO_ADMIN_PUBLIC_KEY:publicPart(key)}));
    } else if(option==='verify') {
      await verifyLive(key);
    } else {
      const url=site+'/admin/#mac='+ticket(key);
      execFileSync('/usr/bin/open',[url],{stdio:'ignore'});
      console.log('已打开 Folio 管理后台。请勿复制或分享临时登录链接。');
    }
  } catch(e) {
    if(e.code==='EEXIST') console.error('本机已有管理员密钥，已保留原文件。');
    else if(e.code==='ENOENT') console.error('未找到这台 Mac 的管理员密钥，请使用最初授权的 Mac 或已绑定的通行密钥。');
    else if(option==='verify') console.error('未通过线上核验，请检查网络和已部署的公钥。',/^HTTP \d+$/.test(e.message)?e.message:'');
    else console.error('无法打开管理后台。请检查本机权限和管理员配置。');
    process.exitCode=1;
  }
}
