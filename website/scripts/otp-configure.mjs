// Read only an explicitly selected local file. Credentials never enter argv, Git or build assets.
import {spawnSync} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {readFileSync,realpathSync,mkdirSync,writeFileSync,statSync} from 'node:fs';
import {homedir} from 'node:os';
import {join,sep} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {loginMethods} from '../src/delivery.js';

const site=fileURLToPath(new URL('../',import.meta.url));
const project=realpathSync(join(site,'..'));
const worker='folio-pdf-app';
const groups={
  email:['OTP_EMAIL_DAILY_LIMIT','FOLIO_EMAIL_FROM','RESEND_API_KEY'],
  sms:['OTP_SMS_DAILY_LIMIT','VOLC_SMS_ACCESS_KEY_ID','VOLC_SMS_ACCESS_KEY_SECRET','VOLC_SMS_ACCOUNT',
    'VOLC_SMS_SIGN','VOLC_SMS_TEMPLATE_ID']
};
const allowed=Object.values(groups).flat();
const ensure=(test,message)=>{if(!test) throw new Error(message);};

export function validate(input) {
  ensure(input && typeof input==='object' && !Array.isArray(input),'请使用 JSON 对象。');
  const values={};
  for(const [name,value] of Object.entries(input)) {
    ensure(allowed.includes(name),'仅允许填写验证码服务的配置项。');
    ensure(typeof value==='string' && value.trim() && value===value.trim() && !/[\r\n\0]/.test(value),'配置项应为单行非空字符串。');
    values[name]=value;
  }
  const active=loginMethods({...values,FOLIO_OTP_SECRET:'x'.repeat(32)});
  ensure(Object.keys(values).length,'请填写至少一个渠道。');
  for(const [method,keys] of Object.entries(groups)) {
    if (!keys.some(k=>k in values)) continue;
    if (values[keys[0]]==='0' && keys.slice(1).every(k=>!(k in values))) continue;
    ensure(active.includes(method),method==='email'?'邮件配置不完整，请检查发件地址和每日限额。':'请检查火山引擎短信密钥、消息组、签名、ST_ 模板编号和每日限额。');
    if (method==='email') ensure(/^re_[a-zA-Z0-9_-]{12,}$/.test(values.RESEND_API_KEY),'请使用有效的 Resend 发送密钥。');
    if (method==='sms') ensure(!/[【】]/.test(values.VOLC_SMS_SIGN),'请填入审核通过的签名文字，不要加【】。');
  }
  return values;
}

function localKey() {
  const dir=join(homedir(),'Library','Application Support','Folio','Login');
  mkdirSync(dir,{mode:0o700,recursive:true});
  const file=join(dir,'identity.key');
  try {writeFileSync(file,randomBytes(32).toString('base64url')+'\n',{flag:'wx',mode:0o600});}
  catch (e) {if(e.code!=='EEXIST') throw e;}
  const value=readFileSync(file,'utf8').trim();
  ensure(/^[\w-]{43}$/.test(value) && (statSync(file).mode&0o077)===0,'请检查这台 Mac 上的账户识别密钥及其文件权限。');
  return value;
}

function wrangler(args,values) {
  const r=spawnSync(process.execPath,[join(site,'node_modules/wrangler/bin/wrangler.js'),'secret',...args,'--name',worker],{
    cwd:site,encoding:'utf8',input:values?JSON.stringify(values):'',timeout:120000,
    env:{...process.env,WRANGLER_HIDE_BANNER:'true',WRANGLER_SEND_METRICS:'false',WRANGLER_LOG:'log',WRANGLER_LOG_SANITIZE:'true'}
  });
  ensure(r.status===0,'Cloudflare 操作未确认，请核对 Wrangler 登录状态与目标服务。');
  return r.stdout;
}

function publish(values) {
  const {name,vars}=JSON.parse(readFileSync(join(site,'wrangler.jsonc'),'utf8'));
  ensure(name===worker && vars.SITE_ORIGIN==='https://foliopdfapp.com','部署目标与 Folio 正式站不一致。');
  const remote=JSON.parse(wrangler(['list','--format','json']));
  ensure(Array.isArray(remote) && remote.every(r=>typeof r?.name==='string'),'无法确认现有密钥。');
  const names=remote.map(r=>r.name);
  const enable=Object.values(groups).some(([limit])=>Number(values[limit])>0);
  if(enable && !names.includes('FOLIO_OTP_SECRET')) {
    ensure(!names.some(k=>allowed.includes(k) && !k.endsWith('_DAILY_LIMIT')),'已有渠道但缺少账户识别密钥，请先恢复原密钥。');
    values.FOLIO_OTP_SECRET=localKey();
  }
  wrangler(['bulk'],values);
  console.log('已提交所选渠道配置。请核对正式站 /api/session 的 loginMethods 和实际送达情况。');
}

function main() {
  const [, ,file,mode,...other]=process.argv;
  ensure(file && (mode===undefined||mode==='--apply') && !other.length,'用法 npm run otp:configure -- /路径/login.json [--apply]');
  const path=realpathSync(file);
  ensure(!path.startsWith(project+sep) && statSync(path).isFile(),'请使用 Folio 仓库以外的本机配置文件。');
  let data;
  try {data=JSON.parse(readFileSync(path,'utf8'));} catch {throw new Error('无法读取 JSON 配置。');}
  const values=validate(data);
  for (const [method,[key]] of Object.entries(groups)) if (key in values)
    console.log((method==='email'?'邮件':'短信')+'每日上限 '+values[key]+' 次');
  if (mode==='--apply') publish(values);
  else console.log('本地格式检查通过。未验证服务商账户，未修改正式站。');
}
if (process.argv[1] && pathToFileURL(process.argv[1]).href===import.meta.url) {
  try {main();} catch (e) {
    console.error(e.code || e instanceof SyntaxError ? '无法读取配置或核实服务状态，请检查文件与权限。' : e.message);
    process.exitCode=1;
  }
}
