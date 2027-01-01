const $=id=>document.getElementById(id);
const pages={overview:'运营概览',downloads:'Mac 下载',members:'用户与会员',orders:'交易订单'};
const downloadRanges={all:'近 90 天',today:'今天',week:'近 7 天',thirty:'近 30 天',month:'本月'};
const downloadInfo='统计官网开始发送 Mac 安装包的次数。重复下载分别计次，同一账户只计一人。保留近 90 天的记录，无法确认下载完成或安装情况。';
const format=new Intl.NumberFormat('zh-CN',{minimumFractionDigits:2,maximumFractionDigits:2});
const money=cents=>'¥'+format.format(cents/100);
const percent=(part,total)=>total?(100*part/total).toFixed(1)+'%':'—';
const day=86400000;
const local=ts=>new Date(ts+8*3600000).toISOString();
export const when=ts=>ts?local(ts).slice(0,16).replace('T',' '):'—';
const exact=ts=>local(ts).slice(0,19).replace('T',' ');
const short=ts=>local(ts).slice(5,10).replace('-','/');
const plans={month:'月卡',year:'年卡'};
const channels={wechat:'微信支付',alipay:'支付宝'};
const statuses={paid:'已付款',pending:'待付款',expired:'已超时',active:'有效会员',soon:'7 天内到期',lapsed:'已到期',free:'免费用户'};
const orderStatus=(r,now)=>r.paid!=null?'paid':r.due>now?'pending':'expired';
const memberStatus=(r,now)=>!r.until?'free':r.until<=now?'lapsed':r.until<=now+7*day?'soon':'active';
const names=(r)=>r.nickname+' · '+r.member;

export function el(tag,content,cls){
  const node=document.createElement(tag);
  if(cls)node.className=cls;
  if(content!=null)node.textContent=content;
  return node;
}
function group(cls,...children){const node=el('div',null,cls);node.append(...children);return node;}
export function button(name,run,cls='text'){
  const btn=el('button',name,cls);btn.type='button';btn.onclick=run;
  return btn;
}
function svg(tag,attrs){
  const node=document.createElementNS('http://www.w3.org/2000/svg',tag);
  for(const [key,value] of Object.entries(attrs))node.setAttribute(key,String(value));
  return node;
}
function icon(name){
  const img=svg('svg',{'aria-hidden':true,viewBox:'0 0 24 24'});
  img.append(svg('use',{href:'#i-'+name}));return img;
}
function pill(status){
  const cls=['paid','active'].includes(status)?'good':['pending','soon'].includes(status)?'amber':'quiet';
  return el('span',statuses[status],'tag '+cls);
}
export function openDialog(title,...nodes){
  $('dialog-title').textContent=title;$('dialog-status').textContent='';
  $('dialog-body').replaceChildren(...nodes);
  if(!$('modal').open)$('modal').showModal();
  $('modal').scrollTop=0;
}
export function closeDialog(){
  if($('modal').open)$('modal').close();
  $('dialog-body').replaceChildren();$('dialog-status').textContent='';
}
function pairs(items){
  const list=el('dl');
  for(const [label,value] of items){
    const data=el('dd');
    data.append(value);
    list.append(el('dt',label),data);
  }
  return list;
}
function summaryCard(title,value,detail,image,run){
  const card=run?button('',run,'panel metric link-card'):el('div',null,'panel metric');
  card.append(group('heading',el('span',title),icon(image)),el('strong',value),el('small',detail));
  return card;
}
function segmented(label,options,selected,change){
  const group=el('div',null,'switch');group.setAttribute('role','group');group.setAttribute('aria-label',label);
  for(const [value,name] of options){
    const b=button(name,()=>{
      for(const item of group.children)item.setAttribute('aria-pressed',String(item===b));
      change(value);
    },'');
    b.setAttribute('aria-pressed',String(value===selected));group.append(b);
  }
  return group;
}

function trend(board,state){
  const figure=el('section',null,'panel trend');
  const plot=el('div',null,'chart-body');
  const heading=el('h2','近期趋势');
  const metrics=segmented('趋势指标',[['cents','收款'],['joined','新增用户'],['downloads','下载']],state.key,key=>{state.key=key;draw();});
  const days=segmented('时间范围',[[7,'7 天'],[30,'30 天']],state.days,days=>{state.days=days;draw();});
  figure.append(group('heading',heading,group('chart-options',metrics,days)),plot);
  function draw(){
    const data=board.series.slice(-state.days);
    const currency=state.key==='cents',values=data.map(d=>d[state.key]);
    const max=Math.max(...values), raw=Math.max(1,max/4);
    const unit=10**Math.floor(Math.log10(raw));
    const step=Math.ceil(unit*[1,2,2.5,3,4,5,6,8,10].find(v=>unit*v>=raw));
    const label=value=>currency?money(value):value+(state.key==='downloads'?' 次':' 人');
    const total=el('strong',label(values.reduce((a,b)=>a+b,0)));
    const sum=group('chart-sum',total,el('span','近 '+state.days+' 天合计'));
    const hover=el('span',null,'hover-label');
    const grid=el('div',null,'chart');
    const axis=el('div',null,'ticks');
    const canvas=el('div',null,'plot');
    const chart=svg('svg',{viewBox:'0 0 600 160',preserveAspectRatio:'none',class:'graph','aria-hidden':true});
    const x=i=>600*i/(values.length-1);
    const y=i=>160-160*values[i]/(step*4);
    for(let k=4;k>=0;k--){
      const amount=k*step;
      axis.append(el('span',max||!k?(currency?'¥'+(amount/100):String(amount)):''));
      chart.append(svg('path',{d:'M0 '+(4-k)*40+'h600',class:'grid-line'}));
    }
    const line=values.map((_,i)=>(i?'L':'M')+x(i)+' '+y(i)).join(' ');
    const grad=svg('linearGradient',{id:'wash',x1:'0',x2:'0',y1:'0',y2:'1'});
    grad.append(svg('stop',{offset:0,'stop-color':'#34b59b','stop-opacity':.23}),svg('stop',{offset:1,'stop-color':'#34b59b','stop-opacity':.01}));
    chart.append(grad,svg('path',{d:line+' L600 160 L0 160Z',fill:'url(#wash)'}),svg('path',{d:line,class:'line'}));
    const mark=svg('g',{visibility:'hidden'});
    const rule=svg('path',{class:'rule'}),dot=svg('circle',{r:4.5});
    mark.append(rule,dot);chart.append(mark);canvas.append(chart);
    if(!max)canvas.append(el('span',currency?'这段时间还没有成功付款':state.key==='downloads'?'这段时间还没有下载':'这段时间还没有新用户','zero-line'));
    const valuesAt=el('input');valuesAt.type='range';valuesAt.min='0';valuesAt.max=String(data.length-1);
    valuesAt.value=valuesAt.max;valuesAt.setAttribute('aria-label','逐日查看趋势');
    const update=i=>{
      const row=data[i];
      const str=short(row.date)+' · '+label(values[i])+(currency?' · '+row.orders+' 笔':'');
      valuesAt.setAttribute('aria-valuetext',str);hover.textContent=str;
      rule.setAttribute('d','M'+x(i)+' 0v160');dot.setAttribute('cx',x(i));dot.setAttribute('cy',y(i));
      mark.setAttribute('visibility','visible');sum.hidden=true;hover.hidden=false;
    };
    const clear=()=>{mark.setAttribute('visibility','hidden');sum.hidden=false;hover.hidden=true;};
    valuesAt.oninput=valuesAt.onfocus=()=>update(Number(valuesAt.value));
    valuesAt.onblur=clear;
    valuesAt.onpointermove=e=>{
      const box=valuesAt.getBoundingClientRect();
      valuesAt.value=String(Math.round((e.clientX-box.left)*(data.length-1)/box.width));
      update(Number(valuesAt.value));
    };
    valuesAt.onpointerleave=()=>{if(document.activeElement!==valuesAt)clear();};
    canvas.append(valuesAt);update(values.length-1);clear();
    const dates=group('dates');
    const n=data.length===7?7:6;
    for(let i=0;i<n;i++)dates.append(el('span',short(data[Math.round(i*(data.length-1)/(n-1))].date)));
    grid.append(axis,canvas,dates);
    plot.replaceChildren(group('chart-readout',sum,hover),grid);
  }
  draw();return figure;
}

function membership({people:p,renewal:r},members){
  const more=button('统计口径',()=>openDialog('统计口径',
    el('p',downloadInfo,'explain'),
    el('p','注册用户包含免费、有效和已到期的账户。付费转化率按曾成功付款的不同账户数除以注册用户数计算。','explain'),
    el('p','有效会员按最近一次支付的周期归类。未来 7 天内到期的会员仍计入有效会员。','explain'),
    el('p','近 30 天续费率按最近 30 天已到期的付费周期计算，其中截至现在已有后续付费周期的计为续费，包含提前续费。分母为零时显示横线。','explain'),
    el('p','收款按系统确认付款的时间汇总，每笔订单只计一次。金额未扣手续费和外部退款。','explain')
  ));
  const panel=group('panel mix',group('heading',el('h2','会员结构'),more));
  const bar=svg('svg',{viewBox:'0 0 100 8',preserveAspectRatio:'none',class:'mix-bar','aria-hidden':true});
  const ratio=p.active?p.monthly/p.active*100:0;
  bar.append(svg('rect',{x:0,width:ratio,height:8,fill:'#087f70'}),svg('rect',{x:ratio,width:p.active?p.annual/p.active*100:0,height:8,fill:'#f3ac68'}));
  const legend=group('legend');
  for(const [name,num,kind] of [['月卡',p.monthly,'month'],['年卡',p.annual,'year']]){
    const b=button(name+' '+num+' 人',()=>members(kind),kind);
    b.prepend(el('i'));legend.append(b);
  }
  const foot=group('mix-rows');
  for(const [label,value,filter] of [
    ['累计付费用户',p.paid+' 人','paid'],['付费转化率',percent(p.paid,p.total)],['近 30 天续费率',percent(r.renewed,r.due)],
    ['7 天内到期',p.soon+' 人','soon']]){
    const row=filter?button('',()=>members(filter),'mix-row action'):el('div',null,'mix-row');
    row.append(el('span',label),el('strong',value));
    if(filter)row.lastChild.append(icon('next'));
    foot.append(row);
  }
  panel.append(bar,legend,foot);return panel;
}

function paymentPanel({channels:enabled,money:m},channelOrders){
  const panel=group('panel payments',group('heading',el('h2','收款渠道'),el('span','累计已确认金额','fine')));
  for(const [code,name] of Object.entries(channels)){
    const yes=enabled.includes(code);
    const link=button('',()=>channelOrders(code),'channel');
    link.append(el('span',name),el('span',yes?'已启用':'未启用','tag '+(yes?'good':'quiet')),el('strong',money(m[code+'Cents'])),icon('next'));
    panel.append(link);
  }
  panel.append(el('p','仅汇总已付款订单，未扣手续费和退款。','fine'));
  return panel;
}

function select(label,choices,value,change){
  const select=el('select');
  select.setAttribute('aria-label',label);
  for(const [key,name] of Object.entries(choices))select.add(new Option(name,key));
  select.value=value||'all';select.onchange=()=>change(select.value);
  return select;
}
function table(rows,kind,now,show,filtered=false,confirmed=false){
  const orders=kind==='orders';
  const downloads=kind==='downloads';
  if(!rows.length){
    return group('empty',icon(orders?'bill':downloads?'download':'users'),
      el('strong',filtered?'没有符合条件的记录':orders?'还没有订单':downloads?'还没有下载记录':'还没有注册用户'),
      el('span',filtered?'可以更换搜索词或清除筛选。':orders?'用户创建订单后，付款状态会显示在这里。':downloads?'用户登录并开始下载安装包后，记录会显示在这里。':'用户注册后，账户会显示在这里。'));
  }
  const events=downloads && rows[0].started!=null;
  const table=el('table',null,kind+(events?' events':''));
  const labels=orders?['订单号','用户','方案','渠道','金额','状态',confirmed?'确认时间':'下单时间']:
    events?['下载账户','当前状态','Mac 版本','下载时间']:
    downloads?['下载账户','当前状态','下载次数','最近版本','首次下载','最近下载']:
    ['用户','会员状态','最近方案','付款次数','累计付款','注册时间','会员到期'];
  const head=table.createTHead().insertRow(),body=table.createTBody();
  for(const label of labels)head.append(el('th',label));
  for(const r of rows){
    const row=body.insertRow();
    const main=button(orders?r.id.slice(0,6)+'…'+r.id.slice(-5):r.nickname,()=>show(r),'record');
    main.title=orders?r.id:r.nickname;
    row.onclick=e=>{if(!e.target.closest('button')&&!getSelection()?.toString())show(r);};
    const person=group('person',orders?el('span',r.nickname):main,el('small',r.member));
    const fields=orders?[main,person,plans[r.term],channels[r.channel],money(r.cents),pill(orderStatus(r,now)),when(confirmed?r.paid:r.created)]:
      events?[person,pill(memberStatus(r,now)),'Folio '+r.version,exact(r.started)]:
      downloads?[person,pill(memberStatus(r,now)),r.requests+' 次','Folio '+r.version,when(r.first),when(r.last)]:
      [person,pill(memberStatus(r,now)),plans[r.term]||'—',String(r.purchases),money(r.cents),when(r.joined),when(r.until)];
    fields.forEach((field,i)=>{
      const cell=row.insertCell();cell.dataset.label=labels[i];cell.append(field);
    });
  }
  return group('table-wrap',table);
}

function section(){
  const hash=location.hash.slice(1);
  return Object.hasOwn(pages,hash)?hash:'overview';
}

export function buildAdmin({load}){
  const page=$('page');
  let stats=null,revision=0,filters={},listResult,searchField;
  const trendState={days:30,key:'cents'};
  let active='';
  function reset(){
    stats=null;active='';revision++;filters={};
    listResult=null;searchField=null;page.replaceChildren();
    $('error').textContent='';$('today').textContent='';$('last').textContent='';
  }
  function go(to,query={}){
    closeDialog();
    if(section()!==to)history.pushState(null,'','#'+to);
    route(query);
  }
  function orderDetail(r,now){
    const id=button(r.id,async()=>{
      try{await navigator.clipboard.writeText(r.id);$('dialog-status').textContent='订单号已复制。';}
      catch{$('dialog-status').textContent='请选中订单号后复制。';}
    },'text order-id');
    id.title='复制订单号';
    openDialog('订单详情',
      group('detail-heading',el('strong',money(r.cents)),pill(orderStatus(r,now))),
      pairs([['订单号',id],['账户',names(r)],['会员方案',plans[r.term]],['收款渠道',channels[r.channel]],['下单时间',when(r.created)],
        [r.paid?'确认付款':'付款截止',when(r.paid||r.due)],['本次延长至',when(r.until)]]),
      button('查看此用户的订单',()=>go('orders',{member:r.member}),'outline full'));
  }
  function memberDetail(r,now){
    openDialog('账户详情',group('detail-heading',el('strong',r.nickname),pill(memberStatus(r,now))),
      pairs([['用户编号',r.member],['注册时间',when(r.joined)],['最近方案',plans[r.term]||'—'],['会员到期',when(r.until)],
        ['付款次数',r.purchases+' 次'],['累计付款',money(r.cents)],['Mac 下载',r.macCount+' 次（近 90 天）'],['最近下载',when(r.lastDownload)]]),
      ...(r.macCount?[button('查看下载记录',()=>go('downloads',{member:r.member,view:'events'}),'outline full')]:[]),
      button('查看此用户的订单',()=>go('orders',{member:r.member}),'outline full'));
  }
  function downloadDetail(r,now){
    const history=r.started!=null;
    const detail=history?[['下载时间',exact(r.started)],['Mac 版本','Folio '+r.version]]:
      [['统计范围',downloadRanges[filters.range||'all']],['下载次数',r.requests+' 次'],['首次下载',exact(r.first)],
        ['最近下载',exact(r.last)],['最近版本','Folio '+r.version]];
    openDialog(history?'下载详情':'账户下载记录',
      group('detail-heading',el('strong',r.nickname),pill(memberStatus(r,now))),
      pairs([['用户编号',r.member],...detail]),
      ...(!history?[button('查看逐次下载明细',()=>go('downloads',{member:r.member,range:filters.range,view:'events'}),'primary full')]:[]),
      button('查看此用户的账户',()=>go('members',{member:r.member}),'outline full'));
  }
  function overview(){
    const {money:m,people:p,now,recent,downloads:d}=stats;
    const members=status=>go('members',{status});
    const metrics=group('metrics',
      summaryCard('今日收款',money(m.dayCents),m.dayOrders+' 笔已付款','wallet',()=>go('orders',{status:'paid',range:'today'})),
      summaryCard('本月收款',money(m.monthCents),'累计 '+money(m.allCents),'calendar',()=>go('orders',{status:'paid',range:'month'})),
      summaryCard('注册用户',p.total,'今日新增 '+p.today+' 人','users',()=>members('all')),
      summaryCard('有效会员',p.active,'累计付费 '+p.paid+' 人','plus',()=>members('active')),
      summaryCard('今日下载',d.today+' 次',d.accounts+' 个下载账户','download',()=>go('downloads',{range:'today'})));
    const latest=group('panel recent',group('heading',el('h2','最近订单'),button('全部订单',()=>go('orders'))),
      table(recent,'orders',now,r=>orderDetail(r,now)));
    const payments=paymentPanel(stats,channel=>go('orders',{status:'paid',channel}));
    page.replaceChildren(metrics,group('duo',trend(stats,trendState),membership(stats,members)),latest,payments);
  }
  async function fetchList(){
    const seq=++revision;
    const current=active;
    $('error').textContent='';
    listResult.setAttribute('aria-busy','true');
    listResult.replaceChildren(el('p','正在读取…','busy'));
    try{
      const data=await load(current,filters);
      if(seq!==revision||!stats)return;
      filters.page=data.page;
      const last=Math.max(1,Math.ceil(data.total/data.pageSize));
      const prev=button('上一页',()=>{filters.page--;fetchList();},'outline');
      const next=button('下一页',()=>{filters.page++;fetchList();},'outline');
      prev.disabled=data.page<=1;next.disabled=data.page>=last;
      const nav=group('pagination',el('span','共 '+data.total+' 条'),group('controls',prev,el('span',data.page+' / '+last),next));
      const filtered=Object.keys(filters).some(k=>k!=='page'&&k!=='view'&&filters[k]&&filters[k]!=='all');
      const details={orders:orderDetail,members:memberDetail,downloads:downloadDetail};
      const nodes=[table(data.rows,current,data.now,r=>details[current](r,data.now),filtered,filters.status==='paid'),nav];
      if(current==='downloads')nodes.unshift(group('subtotal',
        el('span',downloadRanges[filters.range||'all']+' · 仅统计官网发起的下载'),
        el('span',data.accounts+' 个账户 · '+data.requests+' 次下载')));
      if(current==='orders')nodes.unshift(group('subtotal',
        el('span',filters.status==='paid'?'按付款确认时间筛选':'按下单时间筛选'),
        el('span','筛选结果中已付款合计 '+money(data.paidCents))));
      listResult.replaceChildren(...nodes);
      $('last').textContent='更新于 '+local(data.now).slice(11,19);
    }catch(e){
      if(seq!==revision||!stats)return;
      listResult.replaceChildren(group('empty',el('span',e.folio||'暂时无法加载列表。'),button('重新加载',fetchList)));
    }finally{if(seq===revision&&listResult)listResult.removeAttribute('aria-busy');}
  }
  function list(){
    const orders=active==='orders',downloads=active==='downloads';
    const tools=el('form',null,'filters');
    searchField=el('input');searchField.type='search';searchField.value=filters.search||'';
    searchField.placeholder=orders?'订单号、昵称或用户编号':'昵称或用户编号';searchField.maxLength=90;
    searchField.setAttribute('aria-label',searchField.placeholder);searchField.autocomplete='off';
    const query=()=>{
      filters.search=searchField.value.trim();filters.page=1;fetchList();
    };
    tools.onsubmit=e=>{e.preventDefault();query();};
    searchField.onsearch=()=>{if(!searchField.value&&filters.search)query();};
    const pick=(name,choices,label)=>select(label,choices,filters[name],value=>{filters[name]=value;query();});
    const states=orders?{all:'全部状态',paid:'已付款',pending:'待付款',expired:'已超时'}:
      {all:'全部用户',downloaded:'近 90 天下载过 Mac 版',active:'有效会员',soon:'7 天内到期',lapsed:'已到期',free:'免费用户',paid:'有付款记录',repeat:'多次付款',month:'有效月卡',year:'有效年卡'};
    const submit=el('button','搜索','primary');submit.type='submit';
    tools.append(group('search',searchField,submit));
    if(downloads)tools.append(pick('range',downloadRanges,'下载日期'));
    else tools.append(pick('status',states,'状态'));
    if(orders)tools.append(pick('channel',{all:'全部渠道',...channels},'渠道'),pick('term',{all:'全部方案',...plans},'方案'),
      pick('range',{all:'全部日期',today:'今天',month:'本月',week:'近 7 天',thirty:'近 30 天'},'日期'));
    tools.append(button('清除筛选',()=>route()));
    if(filters.member)tools.append(button('用户 '+filters.member+' ×',()=>{delete filters.member;filters.page=1;list();},'tag good'));
    listResult=group('results');
    listResult.setAttribute('aria-live','polite');
    const panel=group('panel directory',tools,listResult);
    if(downloads){
      const mode=segmented('下载视图',[['accounts','按账户汇总'],['events','逐次记录']],filters.view||'accounts',value=>{
        filters.view=value;query();
      });
      panel.prepend(group('heading downloads-head',mode,
        button('统计口径',()=>openDialog('下载统计口径',el('p',downloadInfo,'explain'),
          el('p','按北京时间筛选。首次和最近下载均指筛选期间，会员状态按当前时间显示。续传、安装指南、校验文件和外部下载不计入。','explain')))));
    }
    page.replaceChildren(panel);
    fetchList();
  }
  function route(query={}){
    if(!stats)return;
    revision++;closeDialog();active=section();filters={page:1,...query};
    $('page-title').textContent=pages[active];document.title=pages[active]+' · Folio 管理后台';
    for(const a of document.querySelectorAll('nav a')) {
      if(a.hash==='#'+active)a.setAttribute('aria-current','page');
      else a.removeAttribute('aria-current');
    }
    $('error').textContent='';
    if(active==='overview')overview();else list();
    window.scrollTo(0,0);
  }
  function show(data,first){
    stats=data;
    const date=new Intl.DateTimeFormat('zh-CN',{timeZone:'Asia/Shanghai',year:'numeric',month:'long',day:'numeric',weekday:'short'});
    $('today').textContent=date.format(data.now);
    $('last').textContent='更新于 '+local(data.now).slice(11,19);
    if(first||active!==section())route();
    else if(active==='overview')overview();
    else fetchList();
  }
  return {reset,show,route};
}
