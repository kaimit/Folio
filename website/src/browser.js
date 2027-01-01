import {startAuthentication, startRegistration, browserSupportsWebAuthn} from '@simplewebauthn/browser';
import qr from 'qrcode-generator';
import {samples,filterClips,markdown} from './notebook.js';

const $ = id => document.getElementById(id);
const dialog = $('account'), content = $('account-content'), title = $('account-title'), notice = $('notice');
const fmt = new Intl.DateTimeFormat('zh-CN',{year:'numeric',month:'short',day:'numeric',hour:'2-digit',minute:'2-digit',hour12:false});
const date = ms => fmt.format(new Date(ms));
const money = cents => '¥' + (cents/100).toFixed(2).replace(/\.00$/,'').replace(/(\.\d)0$/,'$1');
const termName = term => term === 'year' ? '年度' : '月度';
const channelName = ch => ch === 'wechat' ? '微信支付' : '支付宝';
let user = null, plans = [], channels = [], notes = false, selected = 'year', ready = false;
let timer = null, version = 0, pendingOrder = null, onward = null;
const active = () => user?.until > Date.now();
const macLinks = document.querySelectorAll('[data-mac]');
const downloadNote = 'Mac 版免费，无需订阅。网站会将版本和下载时间关联到你的账户，保留近 90 天的下载记录。';

function el(tag, str, cls) {
  const node = document.createElement(tag);
  if (str !== undefined) node.textContent = str;
  if (cls) node.className = cls;
  return node;
}
function message(text) { notice.textContent = text; }
function paragraph(str, cls) { return el('p',str,cls); }
function button(str, action, cls='primary') {
  const b = el('button',str,cls);
  b.type = 'button';
  b.addEventListener('click',() => task(b,action));
  return b;
}
async function task(b,action) {
  if (b.disabled) return;
  const current = version;
  b.disabled = true;
  message('');
  try {await action();}
  catch (error) {
    if (current !== version && !dialog.open) return;
    const cancelled = ['NotAllowedError','AbortError'].includes(error.name) || error.code === 'ERROR_CEREMONY_ABORTED';
    message(cancelled ? '验证已取消。可以重试，或改用登录码。' : error.userMessage || '暂时无法完成，请检查网络后重试。');
  } finally { b.disabled = false; }
}
function error(str) {return Object.assign(new Error(str),{userMessage:str});}
async function api(path, data) {
  const request = {credentials:'same-origin', cache:'no-store',signal:AbortSignal.timeout(18000)};
  if (data !== undefined) Object.assign(request,{method:'POST',headers:{'Content-Type':'application/json','X-Folio-Request':'1'},body:JSON.stringify(data)});
  const res = await fetch('/api/' + path,request);
  const body = await res.json();
  if (!res.ok) {
    if (res.status === 401 && user && !path.startsWith('auth/')) {
      user = null; paint(); login();
    }
    throw error(body.error || '操作未完成，请重试。');
  }
  return body;
}
function view(name,...nodes) {
  clearInterval(timer);
  version++;
  title.textContent = name;
  content.replaceChildren(...nodes);
  message('');
  dialog.classList.remove('wide');
  if (!dialog.open) dialog.showModal();
  dialog.scrollTop = 0;
  title.setAttribute('tabindex','-1');
  title.focus({preventScroll:true});
}
dialog.addEventListener('close',() => {
  version++; clearInterval(timer); content.replaceChildren(); message('');
  onward = null; pendingOrder = null;
});
function links(...buttons) {
  const div = el('div',undefined,'links'); div.append(...buttons); return div;
}
function inputForm(label,placeholder,cta,run,opts={}) {
  const form = el('form'), input = el('input'), fieldLabel = el('label',label), submit = el('button',cta,'primary');
  fieldLabel.htmlFor = input.id = 'auth-field'; input.placeholder = placeholder;
  input.type = opts.type || 'text'; input.name = opts.name || 'nickname';
  input.autocomplete = opts.auto || 'nickname'; input.maxLength = opts.max || 32; input.required = true;
  input.setAttribute('autocapitalize','none');input.spellcheck = false;
  submit.type = 'submit'; form.append(fieldLabel,input,submit);
  form.addEventListener('submit',e => {e.preventDefault();task(submit,async() => {
    if (!input.value.trim()) throw error('请完整填写上面的内容。');
    await run(input.value.trim());
  });});
  return {form,input,submit};
}
async function loadSession() {
  const session = await api('session');
  ({user,plans,channels,notes} = session); ready = true; paint();
}
async function passkey(kind,name) {
  const {options} = await api('auth/begin',{kind,name});
  const credential = kind === 'login' ? await startAuthentication({optionsJSON:options}) : await startRegistration({optionsJSON:options});
  complete(await api('auth/finish',{credential}));
}
function register() {
  if (user) return profile();
  const support = browserSupportsWebAuthn();
  const {form,input} = inputForm('昵称','你希望我们怎么称呼你？',support?'用通行密钥注册':'生成登录码并注册',
    async name => support ? passkey('register',name) : registerWithCode(name));
  if (support) form.append(button('改用登录码注册',async() => {
    if (!input.reportValidity()) return;
    await registerWithCode(input.value.trim());
  },'secondary'));
  const policy = paragraph(onward===afterMacLogin?'注册后将免费下载 Mac 版。下载记录会关联你的账户。':'注册仅需昵称。登录码由系统生成，请妥善保存。','minor');
  const privacy = el('a','查看账户隐私'); privacy.href='#privacy';privacy.onclick=() => dialog.close();
  policy.append(' ',privacy);
  view('注册 Folio',paragraph(support?'使用指纹、面容或设备解锁方式创建账户。生物信息保留在你的设备上。':'此浏览器可以使用登录码创建账户。'),form,policy,
    links(button('已有账户，去登录',login,'inline')));
}
async function registerWithCode(name) {
  if (!name) throw error('请填写昵称。');
  view('使用登录码注册',paragraph('昵称为「' + name + '」。请将生成的登录码保存在密码管理器里，它可以直接登录你的账户。'),
    paragraph('未绑定通行密钥且丢失登录码时，无法找回账户。','minor'),
    button('确认注册并生成登录码',async()=>complete(await api('auth/register-code',{name}))),
    button('返回',register,'secondary'));
}
function login(useCode = false) {
  if (user) return profile();
  const download = onward === afterMacLogin;
  if (useCode || !browserSupportsWebAuthn()) {
    const {form} = inputForm('登录码','folio_…','登录',async code=>complete(await api('auth/login-code',{code})),
      {type:'password',name:'password',auto:'current-password',max:64});
    const choices = [button('注册账户',register,'inline')];
    if (browserSupportsWebAuthn()) choices.unshift(button('用通行密钥登录',()=>login(),'inline'));
    view(download?'登录后免费下载':'用登录码登录',paragraph(download?downloadNote:'请输入创建账户时保存的完整登录码。'),form,links(...choices));
  } else {
    view(download?'登录后免费下载':'欢迎回来',paragraph(download?downloadNote:'用创建账户时的通行密钥，或使用你保存的登录码。'),
      button('用通行密钥登录',() => passkey('login')),button('用登录码登录',()=>login(true),'secondary'),
      links(button('还没有账户？去注册',register,'inline')));
  }
}
function complete(data) {
  if (data.user) user = data.user;
  paint();
  if (data.code) {
    const card = el('code',data.code,'code'); card.tabIndex=0;
    const copy = button('复制登录码',async() => {
      try {await navigator.clipboard.writeText(data.code);copy.textContent = '已复制到剪贴板';}
      catch {getSelection().selectAllChildren(card); copy.textContent = '请手动复制选中的内容';}
    },'secondary');
    view('保存你的登录码',paragraph('这串登录码只显示一次。任何拿到它的人都能登录，请保存在密码管理器中，不要发给他人。'),
      card,copy,button(onward===afterMacLogin?'已保存，继续下载':'已保存，继续',finishLogin));
  } else finishLogin();
}
function finishLogin() {
  const fn = onward; onward = null;
  return fn ? fn() : profile();
}
function downloadReady(start) {
  const link=el('a',start?'重新下载':'免费下载 Mac 版','primary');
  link.href=macLinks[0].href;
  const guide=el('a','查看安装指南','inline');
  guide.href='#install';guide.onclick=()=>dialog.close();
  view('下载 Folio 1.2',paragraph('已登录为「'+ user.nickname +'」。适用于 Apple 芯片 Mac 和 macOS 14 以上系统。'),
    paragraph(start?'如果下载没有开始，请点下方按钮。':downloadNote,'minor'),link,links(guide));
  if(start) location.assign(link.href);
}
function afterMacLogin(){downloadReady(true);}
function requestMac(){
  if(user)return downloadReady(false);
  onward=afterMacLogin;
  login();
}
function profile() {
  if (!user) return login();
  const {nickname,until,orders} = user;
  const lines = [el('span',active()?'Folio Plus':'免费账户','pill'),
    paragraph(active() ? '会员有效至 ' + date(until) + '。到期后不会自动扣费。' :
      (until ? '会员已于 ' + date(until) + ' 到期。' : 'Folio 1.2 可直接下载和使用。'))];
  if (notes && (active() || until)) lines.push(button('我的摘录',clipsView));
  if (plans.length) lines.push(button(active() && channels.length?'续费会员':'查看会员方案',()=>{dialog.close();$('pricing').scrollIntoView({block:'start'});history.replaceState(null,'','#pricing');},'secondary'));
  if (orders.length) {
    lines.push(el('h3','订单记录'));
    for (const o of orders) {
      const item=button('',()=>orderView(o),'receipt');
      const name=el('span',termName(o.term) + '会员 · ' + money(o.cents));
      name.append(el('small',date(o.created)));
      item.append(name,el('span',o.paid?'已付款':'待付款'));
      lines.push(item);
    }
  }
  if (!user.hasPasskey && browserSupportsWebAuthn()) lines.push(button('给账户绑定通行密钥',()=>passkey('attach'),'secondary'));
  lines.push(links(button('更换登录码',()=>view('更换登录码？',paragraph('旧登录码会立刻失效，其他设备会退出登录。已绑定的通行密钥仍然可用。'),
      button('生成新登录码',async()=>complete(await api('auth/rotate-code',{}))),button('取消',profile,'secondary')),'inline'),
    button('退出登录', async()=>{await api('auth/logout',{});user=null;paint();dialog.close();},'inline')));
  view(nickname,...lines);
}
function paint() {
  for(const a of macLinks)a.querySelector('span').textContent=user?'免费下载 Mac 版':'登录后免费下载';
  $('mac-privacy').hidden=!user;
  for (const b of document.querySelectorAll('header [data-open]')) b.hidden = (b.dataset.open === 'profile') !== !!user;
  const account = $('account-link');
  account.dataset.open = user ? 'profile' : 'register';
  account.firstChild.textContent = user ? '查看我的账户 ' : '创建免费账户 ';
  const box=$('plan-content'); box.replaceChildren();
  {
    const row=el('div',undefined,'price-row');
    const monthly=plans.find(p=>p.id==='month');
    for (const p of (plans.length?plans:[{id:'month'},{id:'year'}])) {
      const opt=button('',()=>{selected=p.id;paint();$('plan-' + selected).focus({preventScroll:true});},'price');
      opt.id='plan-'+p.id;
      opt.setAttribute('aria-pressed',String(selected===p.id));
      opt.append(el('span',termName(p.id)+'会员'),el('strong',p.cents?money(p.cents):(p.id==='year'?'12 个月':'1 个月')),el('small',p.cents?(p.id==='year'?'12 个月':'1 个月'):'价格待公布'));
      if (p.id==='year' && monthly && monthly.cents*12 > p.cents) {
        opt.querySelector('small').textContent='比月付省 ' + money(monthly.cents*12-p.cents);
      }
      row.append(opt);
    }
    box.append(row);
  }
  $('support-caption').textContent = notes ?
    '摘录手动保存到网页后，可跨设备分类、搜索并导出 Markdown。Mac 版 1.2 保持免费，不会自动上传 PDF 或批注。' :
    (plans.length ? 'Folio 1.2 保持免费下载。成为支持者会员，在网站账户中获得 Plus 标识与会员期限记录。' : '登录后可免费下载 Folio 1.2，查看会员有效期和订单。');
  $('plan-info').textContent = channels.length ?
    '可使用' + channels.map(channelName).join('或') + '付款。' :
    termName(selected) + '方案暂未开放购买。支付宝和微信支付均未启用。';
  $('checkout').hidden = !channels.length;
  $('checkout').textContent = (active()?'续费':'购买') + termName(selected) + '会员';
}
function chooseChannel() {
  if (!user) {onward = chooseChannel;return login();}
  const plan = plans.find(p=>p.id===selected);
  if (!plan || !channels.length) return profile();
  const list = channels.map(ch=>button(channelName(ch) + (ch === 'wechat' ? '扫码' : '网页支付'),async()=>{
    const payment = await api('orders',{term:selected,cents:plan.cents,channel:ch});
    if (ch === 'alipay' && new URL(payment.url).origin === 'https://openapi.alipay.com') {
      location.assign(payment.url);return;
    }
    await orderView(payment);
  },'secondary'));
  view('确认会员订单',paragraph('Folio Plus ' + termName(plan.id) + '会员 · ' + money(plan.cents)),
    paragraph('本次仅付一笔，不自动续费。' + (active()?'从当前到期日顺延。':'付款确认后生效。') + '请确认支付账户和金额。','minor'),
    ...list,button('取消',profile,'inline'));
}
function qrCanvas(value) {
  const code = qr(0,'M'); code.addData(value); code.make();
  const n = code.getModuleCount(), pad=4, unit=6, canvas=el('canvas');
  canvas.width=canvas.height=(n+2*pad)*unit;
  canvas.setAttribute('aria-label','微信付款二维码');
  const ctx=canvas.getContext('2d');
  ctx.fillStyle='white';ctx.fillRect(0,0,canvas.width,canvas.height);
  ctx.fillStyle='#000';
  for(let r=0;r<n;r++)for(let c=0;c<n;c++)if(code.isDark(r,c))ctx.fillRect((c+pad)*unit,(r+pad)*unit,unit,unit);
  return canvas;
}
async function orderView(o) {
  const expired = o.due <= Date.now();
  const lines=[paragraph('Folio Plus ' + termName(o.term) + '会员 · ' + money(o.cents) + ' · ' + channelName(o.channel)),
    paragraph('订单号 ' + o.id,'minor')];
  if (!o.paid && !expired && o.qr) lines.push(qrCanvas(o.qr),paragraph('请用微信扫码，付款前核对商户和金额。'));
  if (!o.paid) {
    lines.push(paragraph(expired?'付款窗口已关闭。如已支付，请查询结果。':'请在 ' + date(o.due) + ' 前支付。未确认时请勿重复付款。','minor'));
    lines.push(button('查询支付结果',async()=>{
      const status = await api('orders/'+o.id+'/refresh',{});
      if (status.paid) {await loadSession();return orderView(status);}
      message('暂未收到付款确认，请稍后再查询。');
    }));
    if (!expired && !o.qr && channels.includes(o.channel) && plans.some(p=>p.id===o.term&&p.cents===o.cents)) {
      lines.push(button('继续支付',async()=>{
        const payment = await api('orders',{term:o.term,cents:o.cents,channel:o.channel});
        if (payment.url && new URL(payment.url).origin === 'https://openapi.alipay.com') location.assign(payment.url);
        else await orderView(payment);
      },'secondary'));
    }
  } else lines.push(paragraph('付款已确认，当前会员有效至 ' + date(user.until) + '。'));
  lines.push(button('返回账户',profile,'secondary'));
  view(o.paid?'付款成功':expired?'订单已超时':'等待付款确认',...lines);
  if (!o.paid && !expired) {
    pendingOrder=o.id;
    const current=version;
    timer=setInterval(async()=>{
      if (!dialog.open || document.hidden || current!==version || pendingOrder!==o.id) return;
      try {
        const status=await api('orders/'+o.id);
        if (current!==version || !dialog.open) return;
        if(status.paid || status.due<=Date.now()) {
          clearInterval(timer);await loadSession();
          if(current===version && dialog.open)await orderView(status);
        }
      } catch { clearInterval(timer); }
    },4500);
  }
}

async function clipsView(preview=false) {
  const data = preview ? {clips:samples} : await api('clips');
  const caption = paragraph(preview?'示例来自内置样刊《潮汐之间》。可以按分类搜索并导出示例。':'只同步你主动保存的文字，请勿粘贴机密资料。','minor');
  const filters=el('div',undefined,'clip-filters');
  const search = el('input'); search.type='search';search.placeholder = '搜索标题、分类或摘录';search.setAttribute('aria-label',search.placeholder);
  const categories = el('select');categories.setAttribute('aria-label','按分类筛选');
  categories.add(new Option('全部分类',''));
  const tags=[...new Set(data.clips.map(c=>c.tag || '未分类'))].sort((a,b)=>a.localeCompare(b,'zh-CN'));
  for(const tag of tags)categories.add(new Option(tag,tag));
  filters.append(search,categories);
  const list = el('div',undefined,'clip-list');
  let found=data.clips;
  const save=button('导出 Markdown',()=>{
    if (!found.length) throw error('当前没有可导出的摘录。');
    const a=el('a');a.href=URL.createObjectURL(new Blob([markdown(found)],{type:'text/markdown;charset=utf-8'}));
    a.download=preview?'Folio-样刊摘录.md':'Folio-摘录.md';a.click();setTimeout(()=>URL.revokeObjectURL(a.href),5000);
  },'inline');
  function filter() {
    found=filterClips(data.clips,search.value,categories.value);
    list.replaceChildren();
    save.disabled=!found.length;
    save.textContent='导出 Markdown（'+found.length+' 条）';
    if(!found.length)list.append(paragraph(data.clips.length?'没有匹配的摘录。':'还没有摘录。','minor'));
    for(const item of found){
      const card=preview ? el('article',undefined,'clip') : button('',()=>editClip(item,tags),'clip');
      const line=el('div',undefined,'clip-heading');
      line.append(el('strong',item.title),el('span',item.tag || '未分类','pill'));
      card.append(line,paragraph(item.content.slice(0,180) + (item.content.length>180?'…':'')));
      if(!preview)card.append(el('small',date(item.modified)));
      list.append(card);
    }
  }
  filter();search.addEventListener('input',filter);categories.addEventListener('change',filter);
  const tools=links(preview?button('关闭预览',()=>dialog.close(),'inline'):button('返回账户',profile,'inline'),save);
  const nodes=[caption,filters,list];
  if(!preview)nodes.push(active()?button('新增摘录',()=>editClip({},tags)):paragraph('会员已过期。可继续查看、删除和导出。'));
  view(preview?'摘录本预览':'我的摘录 · ' + data.clips.length,...nodes,tools);
  dialog.classList.add('wide');
}
$('preview-clips').addEventListener('click',()=>clipsView(true));
function editClip(clip,tags=[]) {
  const form = el('form'), fields={};
  for(const [key,label,len,kind] of [['title','书名或标题',100,'input'],['tag','分类（可选）',32,'input'],['content','摘录与笔记',6000,'textarea']]) {
    const l=el('label',label),field=el(kind);
    field.value=clip[key] || '';field.maxLength=len;field.readOnly=!active();field.required=key!=='tag';
    if(kind==='textarea') field.rows=7;
    if(key==='tag' && tags.length) {
      const list=el('datalist');list.id='clip-categories';field.setAttribute('list',list.id);
      for (const t of tags) list.append(new Option(t,t));
      form.append(list);
    }
    l.htmlFor=field.id='field-'+key;fields[key]=field;form.append(l,field);
  }
  const submit = el('button','保存摘录','primary');submit.type='submit';
  if(active()) form.append(submit);
  form.addEventListener('submit',e=>{e.preventDefault(); task(submit,async()=>{
    await api('clips',{...clip,...Object.fromEntries(Object.entries(fields).map(([k,v])=>[k,v.value]))}); await clipsView();
  });});
  const tools=links(button('返回列表',clipsView,'inline'));
  if(clip.id) tools.append(button('删除摘录',()=>view('删除这条摘录？',paragraph('删除后无法恢复。'),
    button('确认删除',async()=>{await api('clips/delete',{id:clip.id,modified:clip.modified});await clipsView();}),
    button('取消',()=>editClip(clip,tags),'secondary')),'inline'));
  view(clip.id?'查看摘录':'新增摘录',form,tools);dialog.classList.add('wide');
}

for (const b of document.querySelectorAll('[data-open]')) b.addEventListener('click',async()=>{
  if (!ready) try {await loadSession();} catch {view('暂时无法连接',paragraph('请检查网络，稍后重新打开账户。'));return;}
  if(user) return profile();
  if(b.dataset.open==='register')register();else login();
});
$('checkout').addEventListener('click',chooseChannel);
for(const link of macLinks)link.addEventListener('click',async event=>{
  if(user||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)return;
  event.preventDefault();
  if(!ready)try{await initialSession;}catch{return downloadFromLink();}
  if(user)location.assign(link.href);else requestMac();
});
async function downloadFromLink(refresh=true) {
  history.replaceState(null,'',location.pathname);
  if(refresh)try{await loadSession();}catch{
    view('暂时无法连接',paragraph('无法检查登录状态，请稍后重试。'),button('重新连接',()=>downloadFromLink()));
    return;
  }
  requestMac();
}
window.addEventListener('hashchange',()=>{if(location.hash==='#download')downloadFromLink();});
const initialSession=loadSession();
async function start() {
  await initialSession;
  if(location.hash==='#download')return downloadFromLink(false);
  const match=location.hash.match(/^#order-(F[a-f0-9]{30})$/);
  if (match || location.hash==='#account') {
    history.replaceState(null,'',location.pathname);
    const next=async()=>{
      if(!match)return profile();
      try{await orderView(await api('orders/'+match[1]));}catch{profile();message('未找到此账户的订单。');}
    };
    if(user) await next();else{onward=next;login();}
  }
}
start().catch(()=>{
  $('plan-info').textContent='暂时无法加载账户信息，请稍后重试。';
  if(location.hash==='#download')downloadFromLink();
});
