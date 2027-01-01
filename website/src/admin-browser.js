import {startAuthentication,startRegistration,browserSupportsWebAuthn} from '@simplewebauthn/browser';
import {buildAdmin,el,button,when,openDialog,closeDialog} from './admin-view.js';

const $=id=>document.getElementById(id);
let macTicket=location.hash.startsWith('#mac=') ? location.hash.slice(5) : '';
if(macTicket)history.replaceState(null,'',location.pathname);
let board=null, generation=0, expiryTimer, serverDelta=0;
const app=buildAdmin({load:api});
const tabs='BroadcastChannel' in window ? new BroadcastChannel('folio-admin-session') : null;
if(tabs)tabs.onmessage=event=>{if(event.data==='logout')lock('已在其他页面退出管理后台。');};
const errorText=e=>['NotAllowedError','AbortError'].includes(e.name)?'验证已取消。请重试或使用 Mac 启动文件。':
  e.folio || '暂时无法连接。请检查网络后重试。';

async function api(action,data) {
  const options={credentials:'same-origin',cache:'no-store',redirect:'error',signal:AbortSignal.timeout(15000)};
  if(data!==undefined)Object.assign(options,{method:'POST',headers:{'Content-Type':'application/json','X-Folio-Request':'1'},body:JSON.stringify(data)});
  const reply=await fetch('/api/admin/'+action,options);
  const result=await reply.json();
  if(!reply.ok) {
    const err=Object.assign(new Error(),{status:reply.status,folio:result.error});
    if(reply.status===401 && ['orders','members','downloads'].includes(action))lock('登录已到期，请重新登录。');
    throw err;
  }
  return result;
}
function lock(msg='') {
  clearTimeout(expiryTimer);generation++;board=null;
  app.reset();closeDialog();$('shell').hidden=true;$('gate').hidden=false;
  $('login-note').textContent=msg;
  $('passkey').disabled=!browserSupportsWebAuthn();
  if(!browserSupportsWebAuthn()&&!msg)$('login-note').textContent='此浏览器无法使用通行密钥，请用授权 Mac 登录。';
  document.title='管理后台 · Folio';
}
async function refresh(first=false) {
  const current=++generation;
  $('reload').disabled=true;$('error').textContent='';
  try {
    const next=await api('overview');
    if(current!==generation)return;
    board=next;serverDelta=board.now-Date.now();
    clearTimeout(expiryTimer);
    expiryTimer=setTimeout(()=>lock('登录已到期，请重新登录。'),Math.max(0,board.expires-board.now));
    $('gate').hidden=true;$('shell').hidden=false;
    app.show(board,first);
  } catch(e){
    if(current!==generation)return;
    if(e.status===401||e.status===503||!board)lock(first&&e.status===401?'':errorText(e));
    else $('error').textContent=errorText(e)+' 当前显示上次更新的数据。';
  } finally {$('reload').disabled=false;}
}
async function passkey(kind) {
  const {options}=await api('begin',{kind});
  const credential=kind==='enrol'?await startRegistration({optionsJSON:options}):await startAuthentication({optionsJSON:options});
  await api('finish',{credential});
}
function security(){
  if(!board)return;
  const lines=[el('p','本次登录有效至 '+when(board.expires)+'（北京时间）。管理后台只提供查询功能。','explain')];
  if(board.hasPasskey)lines.push(el('div','已绑定管理员通行密钥','tag good'));
  else if(board.enrolUntil>Date.now()+serverDelta && browserSupportsWebAuthn()){
    lines.push(el('p','绑定后，在支持同一通行密钥的设备上访问此页即可登录。只在你信任的设备上操作。','explain'));
    const enrol=button('绑定通行密钥',async()=>{
      enrol.disabled=true;
      $('dialog-status').textContent='请按设备提示完成验证。';
      try {
        await passkey('enrol');
        if(!board)return;
        await refresh();if($('modal').open)security();
      } catch(e){$('dialog-status').textContent=errorText(e);enrol.disabled=false;}
    },'primary');
    lines.push(enrol);
  }else lines.push(el('p','如需绑定通行密钥，请在已授权的 Mac 上双击启动文件，并在 5 分钟内回到此处。','explain'));
  lines.push(el('p','Mac 上的启动文件仍可用于登录。请保护好你的系统账户。','fine'));
  openDialog('登录与安全',...lines);
}
$('security').onclick=security;
$('close').onclick=closeDialog;
$('modal').addEventListener('close',()=>{
  if(!$('modal').open) {$('dialog-body').replaceChildren();$('dialog-status').textContent='';}
});
$('passkey').onclick=async()=>{
  $('passkey').disabled=true;$('login-note').textContent='请按设备提示完成验证。';
  try {await passkey('login'); await refresh(true);}
  catch(e){lock(errorText(e));}
};
$('logout').onclick=async()=>{
  $('logout').disabled=true;
  try{
    await api('logout',{});
    tabs?.postMessage('logout');
    history.replaceState(null,'',location.pathname);
    lock('已退出管理后台。');
  }catch(e){$('error').textContent='退出未完成，请检查网络并重试。';}
  finally{$('logout').disabled=false;}
};
$('reload').onclick=()=>refresh();
window.addEventListener('hashchange',()=>{if(board)app.route();});
document.addEventListener('visibilitychange',()=>{
  if(!document.hidden && board && Date.now()+serverDelta>=board.expires)lock('登录已到期，请重新登录。');
});
window.addEventListener('pagehide',()=>lock());
window.addEventListener('pageshow',event=>{if(event.persisted)refresh(true);});
async function boot() {
  if(macTicket){
    try {await api('mac',{ticket:macTicket});}
    catch(e){lock(errorText(e));return;}
    finally{macTicket='';}
  }
  await refresh(true);
}
boot();
