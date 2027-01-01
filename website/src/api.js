import {auth, sessionUser} from './auth.js';
import {loginMethods} from './delivery.js';
import {admin} from './admin.js';
import {day, check, digest, isLocal, json, Problem, readText, text} from './utils.js';
import {alipayNotification, wechatNotification, checkout, reconcile, offers} from './payments.js';

export function originFor(req,env) {
  const url = new URL(req.url);
  const local = isLocal(url);
  check(local || url.origin === env.SITE_ORIGIN,403,'访问地址不正确。');
  return {local, origin:url.origin};
}

async function notify(db,req,env,channel) {
  const ali = channel === 'alipay';
  try {
    const data = await (ali ? alipayNotification(req,env) : wechatNotification(req,env));
    if (data) {
      check(typeof data.id === 'string' && /^F[a-f0-9]{30}$/.test(data.id) && typeof data.transaction === 'string' && data.transaction.length > 0);
      db.settle(data,Date.now());
    }
    return new Response(ali?'success':null,{status:ali?200:204,headers:{'Cache-Control':'no-store'}});
  } catch (err) {
    const status = err instanceof Problem ? err.status : 500;
    return ali ? new Response('failure',{status}) : json({code:'FAIL',message:'Notification not accepted'},status);
  }
}

async function run(db,req,env) {
  const {local, origin} = originFor(req,env);
  const path = new URL(req.url).pathname;
  const now = Date.now();
  db.sweep(now);
  const provider = path.match(/^\/api\/pay\/(alipay|wechat)\/notify$/)?.[1];
  if (req.method === 'POST' && provider) return notify(db,req,env,provider);
  const post = req.method === 'POST';
  check(post || req.method === 'GET',405);
  if (post) {
    check(req.headers.get('origin') === origin && req.headers.get('x-folio-request') === '1',403,'请从 Folio 官网页面重试。');
    check(req.headers.get('content-type')?.split(';')[0] === 'application/json',415);
  }
  const isAdmin = path.startsWith('/api/admin/');
  const {user,hash} = isAdmin ? {} : await sessionUser(db,req,local,now);
  if (!post && path === '/api/session') return json({user:user ? db.profile(user.id) : null, loginMethods:loginMethods(env), ...offers(env)});
  const address = await digest((req.headers.get('cf-connecting-ip') || 'local') + ':' + Math.floor(now/day));
  let input = {};
  if (post) {
    db.limit('post:' + address,150,60000,now);
    try {input = JSON.parse(await readText(req));}
    catch (e) {if (e instanceof Problem) throw e; throw new Problem(400,'请求格式有误。');}
    check(input && typeof input === 'object' && !Array.isArray(input));
  }
  if (isAdmin) return admin(db,req,env,path.slice('/api/admin/'.length),input,{now,origin,local,address});
  if (post && path.startsWith('/api/auth/')) {
    return auth(db,req,path.slice('/api/auth/'.length),input,{user,hash,now,origin,local,address,env});
  }
  check(user,401,'请先登录 Folio。');
  if (path === '/api/orders' && post) {
    const {plans,channels} = offers(env);
    const plan = plans.find(p => p.id === input.term);
    check(channels.includes(input.channel) && plan && !local,503,'尚未开放真实收款。');
    check(input.cents === plan.cents,409,'价格已更新，请刷新页面后确认。');
    db.limit('orders:' + user.id,10,600000,now);
    const order = db.openOrder(user.id,input.channel,plan.id,plan.cents,now);
    const pay = await checkout(order,env);
    return json({id:order.id,due:order.due,term:order.term,cents:order.cents,channel:order.channel,...pay});
  }
  const match = path.match(/^\/api\/orders\/(F[a-f0-9]{30})(\/refresh)?$/);
  if (match && post === !!match[2]) {
    const id = match[1];
    const order = db.one('SELECT * FROM orders WHERE id=? AND uid=?',id,user.id);
    check(order,404,'找不到订单。');
    if (post && !order.paid) {
      db.limit('refresh:' + id,6,60000,now);
      check(!local,503);
      const verified = await reconcile(order,env);
      if (verified) db.settle(verified,Date.now());
    }
    return json(db.one('SELECT id,term,channel,cents,created,due,paid,paid_until AS until FROM orders WHERE id=?',id));
  }
  if (path.startsWith('/api/clips')) {
    check(offers(env).notes,404);
    // Even after expiration, owners may read, export or remove their existing notes.
    if (path === '/api/clips' && !post) return json({clips:db.clips(user.id)});
    if (path === '/api/clips' && post) {
      check(user.paid_until > now,403,'仅在会员有效期内可以新增或编辑摘录。');
      return json({id:db.saveClip(user.id,input,now)});
    }
    if (path === '/api/clips/delete' && post) {
      const id = text(input.id,40,'摘录编号',true);
      check(Number.isSafeInteger(input.modified));
      check(db.one('DELETE FROM clips WHERE id=? AND uid=? AND modified=? RETURNING id',id,user.id,input.modified),409,'这条摘录有变化，请刷新后重试。');
      return json({ok:true});
    }
  }
  throw new Problem(404,'找不到页面。');
}

export async function handleAPI(db,req,env) {
  try {return await run(db,req,env);}
  catch (e) {
    if (e instanceof Problem) return json({error:e.message},e.status);
    // Never log a credential, billing callback, captured text or private key.
    console.error('Folio API operation failed', e.name);
    return json({error:'服务暂时不可用，请稍后重试。'},500);
  }
}
