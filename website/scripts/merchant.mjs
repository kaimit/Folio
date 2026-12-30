// Interactive terminal helper. No credential values appear on the command line.
import {createInterface} from 'node:readline/promises';
import {stdin,stdout} from 'node:process';
import {fileURLToPath} from 'node:url';
import {readFileSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {keyContents,merchantPair} from './merchant-keys.mjs';

const site = fileURLToPath(new URL('../', import.meta.url));
const root = fileURLToPath(new URL('../../', import.meta.url));
const wrangler = fileURLToPath(new URL('../node_modules/wrangler/bin/wrangler.js',import.meta.url));
const config = JSON.parse(readFileSync(new URL('../wrangler.jsonc', import.meta.url),'utf8'));
const name = config.name;
const shell = createInterface({input:stdin,output:stdout});
async function ask(label,valid=/.+/) {
  const answer = (await shell.question(label + '  ')).trim();
  if (!valid.test(answer)) throw Error('格式有误，请检查输入后重试。');
  return answer;
}
async function file(label) {
  const path = (await ask(label + '文件的完整路径')).replace(/^['"]|['"]$/g,'');
  return keyContents(path,root);
}
function apply(fields) {
  if (name !== 'folio-pdf-app' || config.vars.SITE_ORIGIN !== 'https://foliopdfapp.com') throw Error('网站部署目标不匹配。');
  const result=spawnSync(process.execPath,[wrangler,'secret','bulk','--name',name],{
    cwd:site,input:JSON.stringify(fields),stdio:['pipe','pipe','pipe'],timeout:110000,
    env:{...process.env,WRANGLER_SEND_METRICS:'false',WRANGLER_LOG_SANITIZE:'true',WRANGLER_HIDE_BANNER:'true'}
  });
  if (result.status !== 0) throw Error('无法确认是否写入成功，请先在 Cloudflare 的变量与机密页面核对名称和部署状态。');
  console.log('已写入 Cloudflare。请在官网核对会员方案及支付渠道。');
}

async function main() {
  if(!stdin.isTTY) throw Error('请在自己的终端中交互运行。');
  console.log('Folio 官网商户配置 · ' + config.vars.SITE_ORIGIN);
  console.log('只输入商户编号及文件路径。不要在聊天或命令行参数中粘贴私钥。');
  const channel = await ask('输入 alipay、wechat、both 或 off（停止接受新订单）',/^(alipay|wechat|both|off)$/);
  const fields={};
  if(channel === 'off') {
    if ((await ask('要关闭新订单，请输入 STOP'))==='STOP') apply({FOLIO_CHECKOUT:'off'});
    else console.log('已取消。');
    return;
  }
  const channels = channel === 'both' ? ['alipay','wechat'] : [channel];
  if(channels.includes('alipay')) {
    fields.ALIPAY_APP_ID = await ask('支付宝开放平台 APPID',/^\d{16,22}$/);
    fields.ALIPAY_SELLER_ID = await ask('收款方 PID',/^\d{16,22}$/);
    const {privatePEM,publicPEM} = merchantPair(await file('支付宝应用私钥'),await file('支付宝平台公钥'));
    fields.ALIPAY_PRIVATE_KEY=privatePEM;
    fields.ALIPAY_PUBLIC_KEY=publicPEM;
  }
  if(channels.includes('wechat')) {
    fields.WX_APP_ID=await ask('微信 AppID',/^wx[A-Za-z0-9]{12,32}$/);
    fields.WX_MCH_ID=await ask('微信支付商户号',/^\d{8,16}$/);
    fields.WX_SERIAL=await ask('商户 API 证书序列号',/^[A-Fa-f0-9]{8,64}$/);
    fields.WX_PLATFORM_KEY_ID=await ask('微信支付公钥 ID',/^PUB_KEY_ID_\d+$/);
    const {privatePEM,publicPEM}=merchantPair(await file('微信商户 API 私钥'),await file('微信支付平台公钥'));
    fields.WX_PRIVATE_KEY=privatePEM;
    fields.WX_PLATFORM_PUBLIC_KEY=publicPEM;
    fields.WX_API_V3_KEY=await file('微信 API v3 密钥的纯文本');
    if(!/^[A-Za-z0-9]{32}$/.test(fields.WX_API_V3_KEY)) throw Error('微信 API v3 密钥应为 32 位字母或数字。');
  }
  console.log('本地格式检查通过。尚未连接支付平台，尚未上传密钥。');
  const month=Number(config.vars.MONTH_CENTS),year=Number(config.vars.YEAR_CENTS);
  const amountOK=[month,year].every(n=>Number.isSafeInteger(n)&&n>0&&n<=1000000);
  if (!amountOK) throw Error('官网尚未确定月费和年费。请先配置并部署价格，再启用收款。');
  console.log('月度 ¥' + (month/100).toFixed(2) + '，年度 ¥' + (year/100).toFixed(2) + '，手动续费。');
  console.log('本次启用 ' + channels.join(' + ') + '。配置写入当前 Cloudflare 账户的 ' + name + ' 后即可接收真实付款。');
  const confirm = await ask('要上传并开通，请输入 ENABLE foliopdfapp.com。其他输入仅检查格式。');
  if (confirm !== 'ENABLE foliopdfapp.com') return console.log('已取消上传。');
  fields.PAY_CHANNELS=channels.join(',');
  fields.FOLIO_CHECKOUT='live';
  apply(fields);
}
try { await main(); }
catch (e) {
  console.error(e.code ? '无法读取或解析本地配置。请检查密钥文件及格式。' : e.message);
  process.exitCode=1;
} finally {shell.close();}
