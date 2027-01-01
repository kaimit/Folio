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
let user = null, plans = [], channels = [], loginMethods = [], notes = false, selected = 'year', ready = false;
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
function message(text,success=false) { notice.textContent = text; notice.classList.toggle('success',success); }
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
    message(cancelled ? '验证已取消。可以重试或选择其他登录方式。' : error.userMessage || '暂时无法完成，请检查网络后重试。');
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
function initialGuest() {
  const root=document.documentElement, data=root.dataset.folioGuest;
  if (!data) return;
  root.removeAttribute('data-folio-guest');
  try {
    const guest=JSON.parse(atob(data));
    if (guest.user===null && [guest.plans,guest.channels,guest.loginMethods].every(Array.isArray)) return guest;
  } catch {
    // A missing or invalid hint falls back to the normal session request.
  }
}
async function loadSession() {
  const session = initialGuest() ?? await api('session');
  ({user,plans,channels,notes,loginMethods=[]} = session); ready = true; paint();
}
async function passkey(kind,name) {
  const {options} = await api('auth/begin',{kind,name});
  const credential = kind === 'login' ? await startAuthentication({optionsJSON:options}) : await startRegistration({optionsJSON:options});
  complete(await api('auth/finish',{credential}));
}
const contactName = ch => ch === 'sms' ? '手机号' : '邮箱';
function privacyLink() {
  const a = el('a','账户隐私');
  a.href='#privacy';
  a.onclick=()=>{dialog.close();$('privacy').open=true;};
  return a;
}
function legacyLogin() {
  const {form,input} = inputForm('登录码','folio_…',onward===afterMacLogin?'登录并下载':'登录',
    async code=>complete(await api('auth/login-code',{code})),
    {type:'password',name:'password',auto:'current-password',max:64});
  view('使用旧版登录码',paragraph('请输入创建账户时保存的完整登录码。'),form,links(button('返回登录',login,'inline')));
  input.focus();
}
function legacyRegister() {
  const {form,input} = inputForm('昵称','如何称呼你？','注册并生成登录码',
    async name=>complete(await api('auth/register-code',{name})));
  view('使用登录码注册',paragraph('请保存下一步生成的登录码。它能直接登录账户，丢失后无法凭昵称找回。'),form,
    links(button('返回',login,'inline')));
  input.focus();
}
function login() {
  if (user) return profile();
  if (loginMethods.length) return contactView(loginMethods[0],false);
  const title = onward === afterMacLogin ? '登录后免费下载' : '登录 Folio';
  const support = browserSupportsWebAuthn();
  const nodes = [paragraph(support ? '用指纹、面容或设备密码验证。通行密钥由设备或密码管理器保存。' : '当前浏览器可以使用登录码。')];
  const older=links(button('用登录码登录',legacyLogin,'inline'),button('用登录码注册',legacyRegister,'inline'));
  if (support) {
    const more=el('details',undefined,'other-signin');
    more.append(el('summary','其他登录方式'),older);
    nodes.push(button('用通行密钥登录',()=>passkey('login')),
      button('首次使用，创建免费账户',()=>passkey('register'),'secondary'),more);
  } else nodes.push(older);
  const policy = paragraph(onward===afterMacLogin ? downloadNote+' ' : 'Mac 版免费，无需订阅。 ','minor');
  policy.append(privacyLink());
  view(title,...nodes,policy);
}

function contactView(channel,bind,previous='',pending) {
  const sms = channel === 'sms', field = contactName(channel);
  const download = onward === afterMacLogin;
  const nodes = [];
  if (bind) {
    nodes.push(paragraph('绑定到「'+user.nickname+'」后，就能用'+field+'登录此账户。'));
  } else if (loginMethods.length > 1) {
    const switcher = el('div',undefined,'login-methods');
    switcher.setAttribute('role','group');
    switcher.setAttribute('aria-label','验证码登录方式');
    for (const method of loginMethods) {
      const tab = button(method==='sms'?'手机验证码':'邮箱验证码',()=>contactView(method,false),'method');
      tab.setAttribute('aria-pressed',String(method===channel));
      switcher.append(tab);
    }
    nodes.push(switcher);
  }
  const getLabel=()=>pending && input.value.trim()===previous && pending.sentAt+pending.expiresIn*1000>Date.now()
    ? '输入已收到的验证码' : '获取验证码';
  const {form,input,submit} = inputForm(field,sms?'请输入 11 位手机号':'name@example.com','获取验证码',async contact=>{
    const request = {channel,contact,purpose:bind?'bind':'login'};
    if (pending && contact===previous && pending.sentAt+pending.expiresIn*1000>Date.now()) return verifyView(request,pending);
    const current = version;
    submit.textContent='正在发送…';
    input.readOnly=true;
    try {
      const sent = await api('auth/send-otp',request);
      if (current===version && dialog.open) verifyView(request,sent);
    } finally {submit.textContent=getLabel();input.readOnly=false;}
  },sms ? {type:'tel',name:'tel',auto:'tel-national',max:32} : {type:'email',name:'email',auto:'email',max:254});
  input.value = previous;
  submit.textContent=getLabel();
  input.addEventListener('input',()=>{submit.textContent=getLabel();});
  if (sms) {
    const row=el('div',undefined,'phone-field');
    const prefix=el('span','+86');
    prefix.id='dial-code';input.setAttribute('aria-describedby',prefix.id);
    input.before(row);row.append(prefix,input);
  }
  nodes.push(form);
  const policy=paragraph(bind?'仅用于验证你的身份。 ':('首次验证后自动注册。'+(download?'Mac 版免费，下载记录将关联到账户。':'')+' '),'minor');
  policy.append(privacyLink());nodes.push(policy);
  if (bind) nodes.push(links(button('返回我的账户',profile,'inline')));
  else {
    const old = el('div',undefined,'existing-account');
    old.append(paragraph('旧账户还没绑定'+field+'？请先用原方式登录。','minor'));
    const options = links();
    if (browserSupportsWebAuthn()) options.append(button('通行密钥登录',()=>passkey('login'),'inline'));
    options.append(button('旧版登录码登录',legacyLogin,'inline'));
    old.append(options);nodes.push(old);
  }
  view(bind?'绑定'+field:download?'登录后免费下载':'登录 Folio',...nodes);
  input.focus({preventScroll:true});
}

function verifyView(request,sent) {
  sent.sentAt ??= Date.now();
  const bind = request.purpose === 'bind', sms = request.channel === 'sms';
  const cta = bind ? '确认绑定' : onward===afterMacLogin ? '登录并下载' : '登录';
  const change = button('修改'+contactName(request.channel),()=>contactView(request.channel,bind,request.contact,sent),'inline');
  const description = paragraph('已发送至 ');
  description.append(el('strong',sent.hint),' · '+sent.expiresIn/60+' 分钟有效');
  const {form,input,submit} = inputForm('6 位验证码','',cta,async code=>{
    if (!/^\d{6}$/.test(code)) {input.focus();throw error('请输入 6 位数字验证码。');}
    const current=version;
    submit.textContent='正在验证…';
    resend.disabled=true;
    try {
      const result=await api('auth/verify-otp',{...request,code});
      if (current===version && dialog.open) {
        complete(result);
        if(bind)message(contactName(request.channel)+'已绑定，可以用它登录了。',true);
      } else {user=result.user;paint();}
    } catch (e) {input.select();throw e;}
    finally {submit.textContent=cta;updateResend();}
  },{name:'otp',auto:'one-time-code',max:16});
  input.inputMode='numeric';input.className='digits';
  input.addEventListener('input',()=>{input.value=input.value.normalize('NFKC').replace(/\D/g,'').slice(0,6);});
  const retryAt=sent.sentAt+sent.retryAfter*1000;
  const resend=button('重新发送',async()=>{
    const current=version;
    submit.disabled=true;
    resend.textContent='正在发送…';
    try {
      const next=await api('auth/send-otp',request);
      if (current===version && dialog.open) verifyView(request,next);
    } finally {submit.disabled=false;resend.textContent='重新发送';}
  },'inline');
  function updateResend() {
    const seconds=Math.ceil((retryAt-Date.now())/1000);
    resend.disabled=seconds>0;
    resend.textContent=seconds>0?seconds+' 秒后重发':'重新发送';
    if (seconds<=0 && resend.isConnected) clearInterval(timer);
  }
  view(sms?'查看手机短信':'查看邮箱',description,form,links(change,resend),
    paragraph(sms?'请勿向他人透露验证码。':'未收到邮件？请检查垃圾邮件文件夹。','minor'));
  updateResend();
  if(retryAt>Date.now())timer=setInterval(updateResend,1000);
  input.focus({preventScroll:true});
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
  const methods = [...new Set([...loginMethods,...Object.keys(user.contacts||{})])];
  if (methods.length) lines.push(el('h3','登录方式'));
  for (const method of methods) {
    const hint=user.contacts?.[method];
    if (hint) {
      const row=el('div',undefined,'receipt');
      row.append(el('span',contactName(method)),el('span',hint));
      lines.push(row);
    } else lines.push(button('绑定'+contactName(method),()=>contactView(method,true),'secondary'));
  }
  if (!user.hasPasskey && browserSupportsWebAuthn()) lines.push(button('绑定通行密钥',()=>passkey('attach'),'secondary'));
  const settings=links(button('修改昵称',()=>{
    const {form,input}=inputForm('昵称','请输入昵称','保存',async name=>complete(await api('auth/nickname',{name})));
    input.value=user.nickname;
    view('修改昵称',form,links(button('取消',profile,'inline')));
    input.select();
  },'inline'));
  settings.append(button('登录码管理',()=>view('生成新的登录码？',paragraph('登录码可直接登录你的账户。生成后旧登录码会立刻失效，其他设备会退出登录。已绑定的登录方式仍然可用。'),
      button('生成新登录码',async()=>complete(await api('auth/rotate-code',{}))),button('取消',profile,'secondary')),'inline'),
    button('退出登录', async()=>{await api('auth/logout',{});user=null;paint();dialog.close();},'inline'));
  lines.push(settings);
  view(nickname,...lines);
}
function paint() {
  for(const a of macLinks)a.querySelector('span').textContent=user?'免费下载 Mac 版':'登录后免费下载';
  $('mac-privacy').hidden=!user;
  for (const b of document.querySelectorAll('header [data-open]')) b.hidden = (b.dataset.open === 'profile') !== !!user;
  const account = $('account-link');
  account.dataset.open = user ? 'profile' : 'login';
  account.firstChild.textContent = user ? '查看我的账户 ' : '登录或注册 ';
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

// Reuse the startup request if a visitor opens the account before it finishes.
let pendingSession;
function checkSession() {
  return pendingSession ??= loadSession().catch(error=>{
    $('plan-info').textContent='暂时无法加载账户信息，请稍后重试。';
    throw error;
  }).finally(()=>{pendingSession=null;});
}
async function openWhenReady(next,refresh=false) {
  if (!ready || refresh) {
    view('正在确认登录状态…');
    const current=version;
    try {await checkSession();}
    catch {
      if (dialog.open && current===version) view('暂时无法连接',paragraph('请检查网络后重试。'),
        button('重新连接',()=>openWhenReady(next,true)));
      return;
    }
    if (!dialog.open || current!==version) return;
  }
  return next();
}
for (const b of document.querySelectorAll('[data-open]')) b.addEventListener('click',event=>{
  if (b.href && (event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)) return;
  event.preventDefault();
  openWhenReady(profile);
});
$('checkout').addEventListener('click',chooseChannel);
for(const link of macLinks)link.addEventListener('click',event=>{
  if(user||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)return;
  event.preventDefault();
  openWhenReady(()=>user ? afterMacLogin() : requestMac());
});
// Native links keep the first click as a fragment while this module is loading.
function openFragment() {
  const download=location.hash==='#download';
  if (!download && location.hash!=='#account') return false;
  history.replaceState(null,'',location.pathname);
  openWhenReady(download ? requestMac : profile,download);
  return true;
}
window.addEventListener('hashchange',openFragment);
document.querySelector('.account-loading')?.remove();
async function openReturnedOrder() {
  const match=location.hash.match(/^#order-(F[a-f0-9]{30})$/);
  if (match) {
    history.replaceState(null,'',location.pathname);
    const next=async()=>{
      try{await orderView(await api('orders/'+match[1]));}catch{profile();message('未找到此账户的订单。');}
    };
    if(user) await next();else{onward=next;login();}
  }
}
if (!openFragment()) checkSession().then(openReturnedOrder,()=>{});
