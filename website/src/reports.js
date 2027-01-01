import {day, hour, beijingDay, downloadStart, check, text} from './utils.js';
import {offers} from './payments.js';

const offset = 8*hour;
const latestTerm = '(SELECT o.term FROM orders o WHERE o.uid=a.id AND o.paid IS NOT NULL ORDER BY o.paid_until DESC LIMIT 1)';
const paidByUser = '(SELECT COUNT(*) FROM orders o WHERE o.uid=a.id AND o.paid IS NOT NULL)';
const orderFields = 'o.id,o.channel,o.term,o.cents,o.created,o.due,o.paid,o.paid_until AS until,a.nickname,substr(a.id,1,10) AS member';
const orderSource = 'orders o JOIN accounts a ON a.id=o.uid';

function calendar(now) {
  const today = beijingDay(now);
  const at = new Date(now+offset);
  const month = Date.UTC(at.getUTCFullYear(),at.getUTCMonth(),1)-offset;
  return {today,month,week:today-6*day,thirty:today-29*day};
}

export function overview(db,now,env) {
  const {today,month}=calendar(now);
  const start = today-29*day;
  const people = db.one(
    'SELECT COUNT(*) AS total, COUNT(*) FILTER(WHERE joined>=?) AS today,'+
    ' COUNT(*) FILTER(WHERE joined>=?) AS month, COUNT(*) FILTER(WHERE paid_until>?) AS active,'+
    ' COUNT(*) FILTER(WHERE paid_until>? AND paid_until<=?) AS soon FROM accounts',
    today,month,now,now,now+7*day
  );
  const counts = db.one(
    'SELECT COUNT(*) AS paid,COUNT(*) FILTER(WHERE n>1) AS repeat FROM '+
    '(SELECT uid,COUNT(*) AS n FROM orders WHERE paid IS NOT NULL GROUP BY uid)'
  );
  const mix = db.many('SELECT '+latestTerm+' AS term,COUNT(*) AS n FROM accounts a WHERE paid_until>? GROUP BY 1',now);
  // One renewal opportunity per already-ended paid period. A prepayment counts, too.
  const renewal = db.one(
    'SELECT COUNT(*) AS due,COUNT(*) FILTER(WHERE EXISTS('+
    'SELECT 1 FROM orders r WHERE r.uid=o.uid AND r.paid IS NOT NULL AND r.paid_until>o.paid_until)) AS renewed '+
    'FROM orders o WHERE o.paid IS NOT NULL AND o.paid_until>? AND o.paid_until<=?',now-30*day,now
  );
  const money = db.one(
    'SELECT COUNT(*) AS orders,COALESCE(SUM(cents),0) AS allCents,'+
    ' COALESCE(SUM(cents) FILTER(WHERE paid>=?),0) AS dayCents,COUNT(*) FILTER(WHERE paid>=?) AS dayOrders,'+
    ' COALESCE(SUM(cents) FILTER(WHERE paid>=?),0) AS monthCents,COUNT(*) FILTER(WHERE paid>=?) AS monthOrders,'+
    " COALESCE(SUM(cents) FILTER(WHERE channel='wechat'),0) AS wechatCents,"+
    " COALESCE(SUM(cents) FILTER(WHERE channel='alipay'),0) AS alipayCents FROM orders WHERE paid IS NOT NULL",
    today,today,month,month
  );
  const series = Array.from({length:30},(_,i)=>({date:start+i*day,cents:0,orders:0,joined:0,downloads:0}));
  for (const p of db.many('SELECT CAST((started-?)/? AS INTEGER) AS i,COUNT(*) AS n FROM mac_downloads WHERE started BETWEEN ? AND ? GROUP BY 1',start,day,start,now)) {
    series[p.i].downloads=p.n;
  }
  const downloads=db.one('SELECT COUNT(*) AS today,COUNT(DISTINCT uid) AS accounts FROM mac_downloads WHERE started BETWEEN ? AND ?',today,now);
  for (const p of db.many('SELECT CAST((paid-?)/? AS INTEGER) AS i,SUM(cents) AS cents,COUNT(*) AS n FROM orders WHERE paid BETWEEN ? AND ? GROUP BY 1',start,day,start,now)) {
    series[p.i].cents=p.cents; series[p.i].orders=p.n;
  }
  for (const p of db.many('SELECT CAST((joined-?)/? AS INTEGER) AS i,COUNT(*) AS n FROM accounts WHERE joined BETWEEN ? AND ? GROUP BY 1',start,day,start,now)) {
    series[p.i].joined=p.n;
  }
  const recent = db.many('SELECT '+orderFields+' FROM '+orderSource+' ORDER BY o.created DESC,o.id LIMIT 5');
  return {now,people:{...people,...counts,monthly:mix.find(t=>t.term==='month')?.n||0,annual:mix.find(t=>t.term==='year')?.n||0},
    money,renewal,series,recent,downloads,channels:offers(env).channels};
}

function choice(value,allowed) {
  if (value === undefined) return 'all';
  check(value==='all'||allowed.includes(value),400,'筛选条件无效。');
  return value;
}

export function records(db,section,f,now) {
  const pageSize=20, page=f.page??1;
  check(Number.isSafeInteger(page) && page>0 && page<=1000000,400,'页码无效。');
  const orders=section==='orders';
  const downloads=section==='downloads';
  const query=text(f.search??'',90,'搜索条件');
  const clauses=[],args=[];
  function where(clause,...fields){clauses.push(clause);args.push(...fields);}
  if(query) {
    // Literal search only. Keep customer-provided data out of URLs and identifiers.
    const basis='instr(lower(a.nickname),lower(?))>0 OR instr(substr(a.id,1,10),?)>0';
    if(orders) where('('+basis+' OR instr(lower(o.id),lower(?))>0)',query,query,query);
    else where('('+basis+')',query,query);
  }
  if(f.member!==undefined && f.member!=='') {
    check(typeof f.member==='string' && /^[\w-]{10}$/.test(f.member));
    where('substr(a.id,1,10)=?',f.member);
  }
  const fieldArgs=[];
  let fields,source,sort,group='';
  if(downloads) {
    const range=choice(f.range,['today','month','week','thirty']);
    const since=range==='all'?downloadStart(now):calendar(now)[range];
    where('d.started BETWEEN ? AND ?',since,now);
    check(f.view===undefined||['accounts','events'].includes(f.view),400,'下载视图无效。');
    source='mac_downloads d JOIN accounts a ON a.id=d.uid';
    fields='a.nickname,substr(a.id,1,10) AS member,a.paid_until AS until,';
    if(f.view==='events') {
      fields+='d.started,d.version';
      sort='d.started DESC,d.id DESC';
    }else{
      fields+='MIN(d.started) AS first,MAX(d.started) AS last,COUNT(*) AS requests,'+
        '(SELECT v.version FROM mac_downloads v WHERE v.uid=a.id AND v.started<=? ORDER BY v.started DESC,v.id DESC LIMIT 1) AS version';
      fieldArgs.push(now);
      group=' GROUP BY d.uid';
      sort='last DESC,d.uid';
    }
  } else if(orders) {
    fields=orderFields;source=orderSource;sort='o.created DESC,o.id';
    const status=choice(f.status,['paid','pending','expired']);
    if(status==='paid'){
      where('o.paid IS NOT NULL');
      sort='o.paid DESC,o.id';
    }
    if(status==='pending')where('o.paid IS NULL AND o.due>?',now);
    if(status==='expired')where('o.paid IS NULL AND o.due<=?',now);
    const range=choice(f.range,['today','month','week','thirty']);
    if(range!=='all')where(status==='paid'?'o.paid>=?':'o.created>=?',calendar(now)[range]);
    const channel=choice(f.channel,['wechat','alipay']);
    if(channel!=='all')where('o.channel=?',channel);
    const term=choice(f.term,['month','year']);
    if(term!=='all')where('o.term=?',term);
  } else {
    fields='a.nickname,substr(a.id,1,10) AS member,a.joined,a.paid_until AS until,'+latestTerm+' AS term,'+
      '(SELECT COUNT(*) FROM mac_downloads d WHERE d.uid=a.id AND d.started BETWEEN ? AND ?) AS macCount,'+
      '(SELECT MAX(d.started) FROM mac_downloads d WHERE d.uid=a.id AND d.started BETWEEN ? AND ?) AS lastDownload,'+
      paidByUser+' AS purchases,(SELECT COALESCE(SUM(o.cents),0) FROM orders o WHERE o.uid=a.id AND o.paid IS NOT NULL) AS cents';
    fieldArgs.push(downloadStart(now),now,downloadStart(now),now);
    source='accounts a';sort='a.joined DESC,a.id';
    const status=choice(f.status,['active','soon','lapsed','free','paid','repeat','month','year','downloaded']);
    if(status==='downloaded')where('EXISTS(SELECT 1 FROM mac_downloads d WHERE d.uid=a.id AND d.started BETWEEN ? AND ?)',downloadStart(now),now);
    if(['active','soon','month','year'].includes(status)) {
      where('a.paid_until>?',now);
      sort='a.paid_until,a.id';
    }
    if(status==='soon')where('a.paid_until<=?',now+7*day);
    if(status==='free')where('a.paid_until=0');
    if(status==='lapsed')where('a.paid_until>0 AND a.paid_until<=?',now);
    if(status==='paid')where(paidByUser+'>0');
    if(status==='repeat')where(paidByUser+'>1');
    if(status==='month'||status==='year')where(latestTerm+'=?',status);
  }
  const from=' FROM '+source+(clauses.length?' WHERE '+clauses.join(' AND '):'');
  const sums=orders?',COALESCE(SUM(o.cents) FILTER(WHERE o.paid IS NOT NULL),0) AS paidCents':'';
  const totals=downloads?db.one('SELECT COUNT(*) AS requests,COUNT(DISTINCT d.uid) AS accounts'+from,...args):
    db.one('SELECT COUNT(*) AS total'+sums+from,...args);
  if(downloads)totals.total=group?totals.accounts:totals.requests;
  const {total}=totals;
  const current=Math.min(page,Math.max(1,Math.ceil(total/pageSize)));
  const rows=db.many('SELECT '+fields+from+group+' ORDER BY '+sort+' LIMIT ? OFFSET ?',...fieldArgs,...args,pageSize,(current-1)*pageSize);
  return {rows,...totals,page:current,pageSize,now};
}
