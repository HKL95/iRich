import Foundation

/// The computer page's script, in four parts: basics, the iPhone's cards, the pages, and the forms.
enum WebScript {
    static let base = #"""
const zh=navigator.language.startsWith('zh')?{"Enter the code shown on your iPhone. Keep iRich open there.":"输入 iPhone 上显示的代码，并让 iRich 保持打开。","Open my records":"打开我的记录","Code":"代码","Ledger":"账本","Add record":"记一笔",
"Records":"明细","Statistics":"统计","Accounts":"账户","Claims":"待报销","Budgets":"预算","Categories":"分类","Week":"周","Month":"月","Year":"年","All":"全部","Previous":"上一个","Next":"下一个","Today":"今天",
"Search":"搜索","All accounts":"全部账户","All categories":"全部分类","All types":"全部类型","Export to CSV":"导出为 CSV","Select":"选择","Select all":"全选","selected":"已选","Change to category":"改分类","Change to account":"改账户","Add a tag":"添加标签","Apply":"应用",
"Expense":"支出","Income":"收入","Transfer":"转账","Balance":"结余","Uncategorised":"未分类","No records here.":"没有记录。","Nothing to show yet.":"暂无内容。",
"Amount":"金额","Date":"日期","Category":"分类","Account":"账户","From account":"转出账户","To account":"转入账户","Payee":"收款方","Note":"备注","Tags, separated by commas":"标签，用逗号分隔",
"To claim":"待报销","Exclude from budget":"不计入预算","Exclude from income/expense":"不计入收支","None":"无","Choose":"请选择","Save":"保存","Save and add another":"保存并再记一笔","Cancel":"取消","Delete":"删除","Delete for good":"确认删除","Duplicate":"复制","Refund":"退款","New record":"新记录","Edit record":"编辑记录",
"Settled claims can only be changed on your iPhone.":"已报销的记录只能在 iPhone 上修改。","Paid back":"已报销","Waiting to be paid back":"待报销","Show paid back":"显示已报销","Hide paid back":"隐藏已报销","Nothing is waiting to be paid back.":"没有待报销的记录。","Amount paid back":"还款金额","Keep the rest waiting":"剩余部分继续待报销",
"Add budget":"添加预算","Edit budget":"编辑预算","Total budget":"总预算","Period":"周期","Budget amount":"预算金额","left":"剩余","over budget":"超出预算","No budgets yet.":"还没有预算。",
"Add account":"添加账户","Edit account":"编辑账户","Name":"名称","Type":"类型","Currency":"货币","Balance now":"当前余额","Count in net worth":"计入净资产","Changing the balance records one adjustment for the difference.":"更改余额会为差额记一笔调整。","Deleting an account keeps its records.":"删除账户会保留其记录。","Drag to reorder.":"拖动可排序。",
"Add category":"添加分类","Edit category":"编辑分类","Add subcategory":"添加子分类","Parent category":"上级分类","None (main category)":"无（一级分类）","Icon":"图标","Colour":"颜色","Move its records to":"将其记录移到","Add ledger":"添加账本","Rename ledger":"重命名账本","Edit":"编辑",
"Templates":"模板","Your iPhone is not answering. Open iRich on it, and check that computer mode is on.":"iPhone 没有响应。请在 iPhone 上打开 iRich，并确认电脑模式已开启。","Net worth":"净资产","Total":"合计","In":"流入","Out":"流出"}:{};
const tr=s=>zh[s]||s,$=id=>document.getElementById(id);
if(zh.Save){document.documentElement.lang='zh-Hans';for(const e of document.querySelectorAll('[data-t]'))e.textContent=tr(e.textContent);for(const e of document.querySelectorAll('[aria-label]'))e.setAttribute('aria-label',tr(e.getAttribute('aria-label')))}
let token='',data=null,drawing=0;
async function call(path,body){let r,j;try{r=await fetch(path,{method:body?'POST':'GET',headers:{'X-iRich-Token':token},body:body?JSON.stringify(body):undefined});j=await r.json()}catch{throw new Error(tr('Your iPhone is not answering. Open iRich on it, and check that computer mode is on.'))}if(!r.ok){if(r.status===401){token='';$('app').hidden=true;$('login').hidden=false;$('dialog').close()}throw new Error(j.error)}return j}
const problem=e=>{console.warn(e);return e.message};
function el(tag,cls,...kids){const e=document.createElement(tag);if(cls)e.className=cls;e.append(...kids.filter(k=>k!=null&&k!==false));return e}
function button(label,go,cls){const b=el('button',cls,label);b.type='button';b.onclick=go;return b}
function svg(tag,attrs,...kids){const e=document.createElementNS('http://www.w3.org/2000/svg',tag);for(const k in attrs)e.setAttribute(k,attrs[k]);e.append(...kids);return e}
const tip=(node,text)=>{node.append(svg('title',{},text));return node};
const money=(v,c)=>{c=c||data.baseCurrency;try{return new Intl.NumberFormat(undefined,{style:'currency',currency:c}).format(v)}catch{return Number(v).toFixed(2)+' '+c}};
const short=v=>new Intl.NumberFormat(undefined,{notation:'compact',maximumFractionDigits:1}).format(v);
function say(v){if(v.format==='percent')return Math.round(v.value*100)+'%';if(v.format==='count')return String(v.value);return (v.format==='change'&&v.value>0?'+':'')+money(v.value,v.currency)}
const color=name=>'var(--'+(['blue','cyan','teal','mint','green','yellow','orange','red','pink','purple','indigo','brown'].includes(name)?name:/^#[0-9a-f]{6}$/i.test(name||'')?'accent':'gray')+')';
/* The iPhone draws the signs: symbols come as shapes to colour, banks and photos in their own colours. */
const picture=n=>'/icon?k='+encodeURIComponent(token)+'&n='+encodeURIComponent(n);
function badge(icon,colour,tiny){const b=el('span','badge'+(tiny?' tiny':''));b.style.setProperty('--c',color(colour));b.setAttribute('aria-hidden','true');
if(!icon)b.append('•');else if(/^(brand|photo):/.test(icon)){const i=el('img');i.src=picture(icon);i.alt='';b.append(i)}else if(icon.codePointAt(0)>127)b.append(icon);else{const s=el('span','sym');s.style.setProperty('--m','url("'+picture(icon)+'")');b.append(s)}return b}
const find=(list,id)=>list.find(x=>x.id===id),name=(list,id)=>(find(list,id)||{}).name||'';
const pad=n=>String(n).padStart(2,'0'),local=d=>`${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
const dayName=(t,unit)=>new Date(t*1000).toLocaleDateString(undefined,unit==='month'?{month:'short',year:'2-digit'}:{month:'short',day:'numeric'});
function select(list,value,first){const s=el('select');if(first!=null){const o=el('option','',first);o.value='';s.append(o)}for(const x of list){const o=el('option','',x.name);o.value=x.id;s.append(o)}if([...s.options].some(o=>o.value===value))s.value=value;return s}
function segmented(choices,value,go){const g=el('div','seg');g.setAttribute('role','group');for(const[id,label]of choices){const b=button(label,()=>go(id));b.setAttribute('aria-pressed',id===value);g.append(b)}return g}
"""#

    static let cards = #"""
/* Cards, as they are arranged on the iPhone. */
const palette=['blue','orange','teal','yellow','pink','green','purple','red'];
function legend(list){if(list.length<2)return null;return el('div','legend',...list.map(s=>{const i=el('i');i.style.background=color(s.color);return el('span','',i,s.name)}))}
function axis(c){if(c.names.length)return null;const d=c.dates;return d.length?el('div','axis',el('span','',dayName(d[0],c.unit)),el('span','',dayName(d[d.length-1],c.unit))):null}
function bars(c,stacked){const n=c.names.length||c.dates.length,W=Math.max(n*12,240),H=100,totals=i=>c.series.reduce((t,s)=>t+Math.max(0,s.values[i]||0),0);
const all=c.series.flatMap(s=>s.values.map(v=>v||0)),top=stacked?Math.max(1,...Array.from({length:n},(_,i)=>totals(i))):Math.max(0,...all),low=Math.min(0,...all),span=(top-low)||1,zero=top/span*H;
const g=svg('svg',{viewBox:`0 0 ${W} ${H}`,preserveAspectRatio:'none',height:'100%',role:'img'}),slot=W/n,each=stacked?1:c.series.length,w=Math.min(18,slot*.78/each);
for(let i=0;i<n;i++){let up=zero;c.series.forEach((s,j)=>{const v=s.values[i];if(v==null||!v)return;const h=Math.max(1,Math.abs(v)/span*H),x=i*slot+(slot-w*each)/2+(stacked?0:j*w);let y=v>0?zero-h:zero;if(stacked){y=up-h;up=y}
const value=c.kind==='stats.kept'?Math.round(v)+'%':c.kind==='stats.sizes'?String(v):money(v);
g.append(tip(svg('rect',{x:x+.5,y,width:Math.max(1,w-1),height:h,rx:Math.min(3,w/3),fill:color(s.color)}),(c.names[i]||dayName(c.dates[i],c.unit))+' · '+s.name+' '+value))})}
g.append(svg('line',{x1:0,x2:W,y1:zero,y2:zero,stroke:'var(--line)','vector-effect':'non-scaling-stroke'}));
const names=c.names.length?el('div','axis',...c.names.map(x=>el('span','',x))):axis(c);return el('div','chart',g,names,legend(c.series))}
function line(c){const n=c.dates.length,W=300,H=100,all=c.series.flatMap(s=>s.values.filter(v=>v!=null)),top=Math.max(0,...all),low=Math.min(0,...all),span=(top-low)||1;
const g=svg('svg',{viewBox:`0 0 ${W} ${H}`,preserveAspectRatio:'none',height:'100%',role:'img'}),x=i=>n<2?W/2:i*W/(n-1),y=v=>H-(v-low)/span*H;
c.series.forEach((s,j)=>{const p=s.values.map((v,i)=>v==null?null:[x(i),y(v)]).filter(Boolean);if(!p.length)return;const d='M'+p.map(q=>q.join(' ')).join('L'),stroke=c.hero&&j===0?'#fff':color(s.color);
if(j===0)g.append(svg('path',{d:d+`L${p[p.length-1][0]} ${y(0)}L${p[0][0]} ${y(0)}Z`,fill:stroke,opacity:.14}));
g.append(svg('path',{d,fill:'none',stroke,'stroke-width':2,'vector-effect':'non-scaling-stroke','stroke-linejoin':'round'}))});
for(let i=0;i<n;i++){const text=dayName(c.dates[i],c.unit)+c.series.map(s=>s.values[i]==null?'':' · '+s.name+' '+money(s.values[i])).join('');g.append(tip(svg('rect',{x:x(i)-W/n/2,y:0,width:W/n,height:H,fill:'transparent'}),text))}
return el('div','chart',g,axis(c),legend(c.series))}
function ring(c){const g=svg('svg',{viewBox:'0 0 42 42',role:'img'}),sum=c.rows.reduce((t,r)=>t+Math.max(0,r.value),0)||1;let at=25;
c.rows.forEach((r,i)=>{const part=Math.max(0,r.value)/sum*100;g.append(tip(svg('circle',{cx:21,cy:21,r:15.915,fill:'none',stroke:color(palette[i%8]),'stroke-width':7,'stroke-dasharray':`${Math.max(0,part-.6)} ${100-Math.max(0,part-.6)}`,'stroke-dashoffset':at}),r.title+' '+money(r.value)));at-=part});
return el('div','ringbox',g,rows(c.rows.map((r,i)=>({...r,icon:'',color:palette[i%8],fraction:null,dot:true}))))}
function rowNode(r,extra){const b=el(r.opens?'button':'div','row');if(r.opens){b.type='button';b.onclick=()=>openRow(r)}
if(r.dot){const d=el('i');d.style.cssText='width:10px;height:10px;border-radius:3px;flex:none;background:'+color(r.color);b.append(d)}else if(r.icon)b.append(badge(r.icon,r.color,true));
const what=el('div','what',el('div','',r.title));if(r.sub&&!r.dot)what.append(el('div','label',r.sub));
if(r.fraction!=null){const m=el('div','meter'),i=el('i');i.style.width=Math.min(100,r.fraction*100)+'%';i.style.background=r.tone==='bad'?'var(--bad)':color(r.color);m.append(i);what.append(m)}
if(r.dot){b.append(what,el('span','label',r.sub))}else b.append(what);if(r.value!=null)b.append(el('span','money '+(r.tone||''),say(r)));if(extra)b.append(extra);return b}
const rows=list=>el('div','rows',...list.map(r=>rowNode(r)));
function calendar(c){const g=el('div','days');if(!c.dates.length)return g;const first=new Date(c.dates[0]*1000),start=data.weekStart-1,lead=(first.getDay()-start+7)%7;
for(let i=0;i<7;i++)g.append(el('div','label',new Date(2026,1,1+(start+i)%7).toLocaleDateString(undefined,{weekday:'narrow'})));
for(let i=0;i<lead;i++)g.append(el('div'));const top=Math.max(1,...c.series[0].values);
c.dates.forEach((t,i)=>{const spent=c.series[0].values[i],got=c.series[1]?c.series[1].values[i]:0,d=el('div','',String(new Date(t*1000).getDate()));
if(spent>0){d.style.background=`color-mix(in srgb,var(--orange) ${Math.round(10+spent/top*40)}%,transparent)`;d.append(el('small','',short(spent)))}if(got>0)d.append(el('small','good',short(got)));d.title=dayName(t)+' · '+money(spent);g.append(d)});return g}
function heat(c){const g=svg('svg',{viewBox:'0 0 540 74',role:'img'}),top=Math.max(1,...c.series[0].values.map(v=>v||0));if(!c.dates.length)return g;const lead=(new Date(c.dates[0]*1000).getDay()-(data.weekStart-1)+7)%7;
c.dates.forEach((t,i)=>{const v=c.series[0].values[i],k=i+lead;g.append(tip(svg('rect',{x:Math.floor(k/7)*10,y:(k%7)*10.5,width:8.6,height:9,rx:2,fill:v>0?'var(--orange)':'var(--line)',opacity:v>0?.25+.75*Math.min(1,v/top):v==null?.4:1}),dayName(t)+' · '+money(v||0)))});return el('div','chart',g,axis(c))}
function weekGrid(c){const g=el('div','days'),top=Math.max(1,...c.series.flatMap(s=>s.values));g.style.gridTemplateColumns='auto repeat(6,1fr)';g.append(el('div'));
for(let h=0;h<24;h+=4)g.append(el('div','label',pad(h)+':00'));
for(const s of c.series){g.append(el('div','label',new Date(2026,1,Number(s.name)).toLocaleDateString(undefined,{weekday:'short'})));for(const v of s.values){const d=el('div','',v>0?short(v):' ');d.style.background=v>0?`color-mix(in srgb,var(--orange) ${Math.round(12+v/top*60)}%,transparent)`:'var(--fill)';g.append(d)}}return g}
function radar(c){const n=c.names.length;if(n<3)return rows(c.names.map((t,i)=>({title:t,value:c.series[0].values[i],format:'money'})));
const g=svg('svg',{viewBox:'-100 -64 200 128',role:'img',height:'100%'}),top=Math.max(1,...c.series.flatMap(s=>s.values)),at=(i,r)=>[Math.sin(i/n*2*Math.PI)*r,-Math.cos(i/n*2*Math.PI)*r];
for(const r of[25,50])g.append(svg('polygon',{points:c.names.map((_,i)=>at(i,r)).join(' '),fill:'none',stroke:'var(--line)'}));
for(const s of[...c.series].reverse())g.append(svg('polygon',{points:s.values.map((v,i)=>at(i,v/top*50)).join(' '),fill:color(s.color),'fill-opacity':.16,stroke:color(s.color),'stroke-width':1.2}));
c.names.forEach((t,i)=>{const[x,y]=at(i,57);g.append(tip(svg('text',{x,y:y+2,'font-size':6,'text-anchor':Math.abs(x)<8?'middle':x>0?'start':'end',fill:'currentColor'},t.length>12?t.slice(0,11)+'…':t),t+' · '+money(c.series[0].values[i])))});
return el('div','chart',g,legend(c.series))}
function treeMap(c){return el('div','map',...c.rows.filter(r=>r.tile).map((r,i)=>{const d=el('div','',r.title,el('div','',money(r.value)));const[x,y,w,h]=r.tile;d.style.cssText=`left:${x*100}%;top:${y*100}%;width:${w*100}%;height:${h*100}%`;d.style.setProperty('--c',color(palette[i%8]));d.title=r.title+' · '+money(r.value);return d}))}
function steps(c){return el('div','rows',...c.rows.map(r=>{const m=el('div','meter'),i=el('i'),[a,b]=r.tile||[0,0];i.style.cssText=`width:${(b-a)*100}%;margin-left:${a*100}%;background:${color(r.color)}`;m.append(i);return el('div','row',el('div','what',el('div','',r.title),m),el('span','money',money(r.value)))}))}
function flow(c){const side=(key,label)=>{const list=c.rows.filter(r=>r.sub===key),sum=list.reduce((t,r)=>t+r.value,0)||1,bar=el('div','meter');bar.style.cssText='display:flex;gap:2px;height:14px';
for(const r of list){const i=el('i');i.style.cssText=`width:${r.value/sum*100}%;background:${color(r.color)}`;i.title=r.title+' · '+money(r.value);bar.append(i)}
return el('div','',el('div','label',tr(label)),bar,el('div','legend',...list.map(r=>{const i=el('i');i.style.background=color(r.color);return el('span','',i,r.title+' '+money(r.value))})))};
return el('div','rows',side('in','In'),side('out','Out'))}
function clock(){const t=el('div','figure'),d=el('div','label'),tick=()=>{const n=new Date();t.textContent=n.toLocaleTimeString(undefined,{hour:'2-digit',minute:'2-digit'});d.textContent=n.toLocaleDateString(undefined,{weekday:'long',day:'numeric',month:'long'});if(t.isConnected)setTimeout(tick,5000)};setTimeout(tick);tick();return el('div','',t,d)}
const charts={bars:c=>bars(c,false),stack:c=>bars(c,true),line,ring,rows:c=>rows(c.rows),calendar,heat,grid:weekGrid,radar,map:treeMap,steps,flow,clock};
function cardNode(c){const small=c.size==='small'||c.size==='slim',box=el('section','card '+c.size+(c.hero?' hero':''));
box.append(el('div','head',badge(c.icon,c.color,true),el('span','',c.title),c.period?el('span','when',c.period):null));
if(c.figure)box.append(el('div','',el('div','figure',say(c.figure)),c.size==='slim'?null:el('div','label',c.figure.label)));
if(c.size==='slim')return box;
if(c.stats.length&&!(small&&c.figure))box.append(el('div','stats',...c.stats.map(s=>el('div','',el('span','label',s.label),el('b','',say(s))))));
if(c.progress!=null){const m=el('div','meter'),i=el('i');i.style.width=c.progress*100+'%';m.append(i);box.append(m,el('div','label',c.progressText.map(v=>v.label+' '+say(v)).join(' · ')))}
const empty=c.chart!=='clock'&&!c.rows.length&&!c.series.some(s=>s.values.some(v=>v));
if(c.chart&&empty){if(!c.figure&&!c.stats.length)box.append(el('div','empty',tr('Nothing to show yet.')))}
else if(c.chart&&!(c.size==='small'&&c.figure)){const n=charts[c.chart](c);box.append(n)}
return box}
"""#

    static let pages = #"""
const pages=[['records','Records','list.bullet.rectangle','blue'],['statistics','Statistics','chart.pie','orange'],['accounts','Accounts','building.columns','teal'],['claims','Claims','person.badge.clock','purple'],['budgets','Budgets','target','red'],['categories','Categories','square.grid.2x2','green']];
const state={page:'records',unit:'month',offset:0,search:'',account:'',category:'',kind:'',selecting:false,paid:false,side:'expense'},picked=new Set();
const ledgerID=()=>$('ledger').value||(data?data.ledgerID:'');
const query=()=>`?unit=${state.unit}&offset=${state.offset}&ledger=${ledgerID()}`;
function periodTitle(){if(state.unit==='all')return tr('All');const a=new Date(data.from*1000),b=new Date(data.to*1000-1000);
if(state.unit==='year')return a.getDate()===1&&a.getMonth()===0?String(a.getFullYear()):dayName(data.from,'month')+' – '+dayName(data.to-1,'month');
if(state.unit==='month'&&a.getDate()===1)return a.toLocaleDateString(undefined,{month:'long',year:'numeric'});return dayName(data.from)+' – '+b.toLocaleDateString(undefined,{month:'short',day:'numeric',year:'numeric'})}
function periodTools(){const go=n=>{state.offset+=n;load()},at=button(periodTitle(),()=>{state.offset=0;load()});at.title=tr('Today');
const prev=button('‹',()=>go(-1)),next=button('›',()=>go(1));prev.setAttribute('aria-label',tr('Previous'));next.setAttribute('aria-label',tr('Next'));
return[segmented([['week',tr('Week')],['month',tr('Month')],['year',tr('Year')],['all',tr('All')]],state.unit,u=>{state.unit=u;state.offset=0;load()}),...(state.unit==='all'?[]:[prev,at,next])]}
let cardData=[],claimData=null;
async function load(){const turn=++drawing;try{const found=await call('/api/data'+query());if(turn!==drawing)return;data=found;
document.documentElement.style.setProperty('--accent',/^#[0-9a-f]{6}$/i.test(data.accent)?data.accent:'#0a84ff');
const chosen=$('ledger').value;$('ledger').replaceChildren(...select(data.ledgers,chosen||data.ledgerID).children);$('ledger').value=find(data.ledgers,chosen)?chosen:data.ledgerID;
const cards=['records','statistics','accounts'].includes(state.page)?(await call('/api/cards'+query()+'&page='+state.page)).cards:[];
const claims=state.page==='claims'?await call('/api/claims?ledger='+ledgerID()):null;if(turn!==drawing)return;cardData=cards;claimData=claims;
$('payees').replaceChildren(...data.payees.map(p=>{const o=el('option');o.value=p;return o}));$('tagNames').replaceChildren(...data.tags.map(p=>{const o=el('option');o.value=p;return o}));
$('error').textContent='';draw()}catch(e){$('error').textContent=problem(e)}}
function draw(){const page=pages.find(p=>p[0]===state.page);$('title').textContent=tr(page[1]);
$('nav').replaceChildren(...pages.map(([id,label,icon,colour])=>{const b=button(tr(label),()=>{state.page=id;state.selecting=false;picked.clear();load()});b.prepend(badge(icon,colour,true));if(id===state.page)b.setAttribute('aria-current','page');return b}));
const focus=document.activeElement&&document.activeElement.id==='search'?document.activeElement.selectionStart:null;
$('tools').replaceChildren();$('view').replaceChildren();views[state.page]();
if(focus!=null&&$('search')){$('search').focus();$('search').setSelectionRange(focus,focus)}}
const cardGrid=()=>el('div','cards',...cardData.map(cardNode));
function shownRecords(){const text=state.search.toLowerCase().trim(),ledger=ledgerID(),family=new Set(data.categories.filter(c=>c.id===state.category||c.parentID===state.category).map(c=>c.id));
return data.items.filter(t=>t.ledgerID===ledger&&(!state.account||t.accountID===state.account||t.toAccountID===state.account)&&(!state.category||family.has(t.categoryID))&&(!state.kind||t.kind===state.kind)
&&(!text||[name(data.categories,t.categoryID),name(data.accounts,t.accountID),name(data.accounts,t.toAccountID),t.payee,t.note,t.tags.map(x=>'#'+x).join(' '),t.amount].join(' ').toLowerCase().includes(text)))}
function recordRow(t,claims){const c=find(data.categories,t.categoryID),account=name(data.accounts,t.accountID),transfer=t.kind==='transfer';
const title=transfer?account+' → '+name(data.accounts,t.toAccountID):c?c.name:tr('Uncategorised');
const detail=[t.payee,t.note,...t.tags.map(x=>'#'+x),transfer?'':account,t.claim?tr('To claim'):t.settled?tr('Paid back'):''].filter(Boolean).join(' · ');
const amount=el('span','money '+(t.kind==='income'?'good':''),(t.kind==='expense'?'-':t.kind==='income'?'+':'')+money(t.amount,t.currency));
const open=()=>{if(state.selecting&&!t.locked){picked.has(t.id)?picked.delete(t.id):picked.add(t.id);draw()}else recordForm(t)};
const b=button('',open,'row');if(state.selecting){const x=el('input');x.type='checkbox';x.checked=picked.has(t.id);x.disabled=t.locked;x.tabIndex=-1;b.append(x)}
b.append(badge(transfer?'arrow.left.arrow.right':c?c.icon:'questionmark',transfer?'gray':c?c.color:'gray'),el('div','what',el('div','',title),el('div','label',detail)),amount);return b}
function dayPanels(list){const groups=new Map();for(const t of list){const k=local(new Date(t.date*1000)).slice(0,10);if(!groups.has(k))groups.set(k,[]);groups.get(k).push(t)}
let count=0;const out=[];for(const items of groups.values()){if(count>600)break;count+=items.length;let spent=0,got=0;for(const t of items){const s=data.stats[t.id];if(s)s.income?got+=Number(s.amount):spent+=Number(s.amount)}
const head=el('h2','',el('span','',new Date(items[0].date*1000).toLocaleDateString(undefined,{weekday:'short',day:'numeric',month:'short',year:'numeric'})),el('span','',[spent?tr('Expense')+' '+money(spent):'',got?tr('Income')+' '+money(got):''].filter(Boolean).join('  ')));
out.push(el('div','panel',head,...items.map(t=>recordRow(t))))}
return out.length?out:[el('div','panel empty',tr('No records here.'))]}
function exportCSV(){const quote=x=>'"'+String(x).replace(/"/g,'""')+'"',rows=[['Date','Type','Amount','Currency','Category','Account','To account','Payee','Note','Tags','Ledger'],...shownRecords().map(t=>[local(new Date(t.date*1000)).replace('T',' ')+':00',t.kind[0].toUpperCase()+t.kind.slice(1),t.amount,t.currency,name(data.categories,t.categoryID),name(data.accounts,t.accountID),name(data.accounts,t.toAccountID),t.payee,t.note,t.tags.join('#'),name(data.ledgers,t.ledgerID)])];
const a=el('a');a.href=URL.createObjectURL(new Blob(['\ufeff'+rows.map(r=>r.map(quote).join(',')).join('\r\n')],{type:'text/csv'}));a.download='iRich.csv';a.click();setTimeout(()=>URL.revokeObjectURL(a.href),5000)}
const act=async go=>{try{await go();await load()}catch(e){$('error').textContent=problem(e)}};
/* The first press asks, the second one does it. */
function twice(label,go,cls){const b=button(label,()=>{if(b.dataset.sure){go()}else{b.dataset.sure='1';b.textContent=tr('Delete for good');setTimeout(()=>{delete b.dataset.sure;b.textContent=label},4000)}},cls||'danger');return b}
function bulkBar(){const category=select(data.categories,'',tr('Change to category')),account=select(data.accounts,'',tr('Change to account')),tag=el('input');tag.placeholder=tr('Add a tag');
return el('div','bulk',el('b','',picked.size+' '+tr('selected')),button(tr('Select all'),()=>{for(const t of shownRecords())if(!t.locked)picked.add(t.id);draw()}),category,account,tag,
button(tr('Apply'),()=>picked.size&&act(async()=>{await call('/api/batch',{ids:[...picked],categoryID:category.value||null,accountID:account.value||null,tag:tag.value||null});picked.clear()}),'primary'),
twice(tr('Delete'),()=>act(async()=>{await call('/api/delete',[...picked]);picked.clear()})),button(tr('Cancel'),()=>{state.selecting=false;picked.clear();draw()}))}
function filters(){const search=el('input');search.type='search';search.id='search';search.placeholder=tr('Search');search.value=state.search;
const kind=select([{id:'expense',name:tr('Expense')},{id:'income',name:tr('Income')},{id:'transfer',name:tr('Transfer')}],state.kind,tr('All types')),account=select(data.accounts,state.account,tr('All accounts')),category=select(data.categories,state.category,tr('All categories'));
const list=el('div');const fill=()=>list.replaceChildren(...dayPanels(shownRecords()));
search.oninput=()=>{state.search=search.value;fill()};kind.onchange=()=>{state.kind=kind.value;fill()};account.onchange=()=>{state.account=account.value;fill()};category.onchange=()=>{state.category=category.value;fill()};fill();
return[el('div','filters',search,kind,account,category,button(tr('Select'),()=>{state.selecting=!state.selecting;picked.clear();draw()}),button(tr('Export to CSV'),exportCSV)),state.selecting?bulkBar():null,list]}
const views={
records(){$('tools').append(...periodTools());$('view').append(cardGrid(),...filters().filter(Boolean))},
statistics(){$('tools').append(...periodTools());$('view').append(cardGrid())},
accounts(){$('tools').append(button(tr('Add account'),()=>accountForm(),'primary'));
const groups=new Map();for(const a of data.accounts){if(!groups.has(a.group))groups.set(a.group,[]);groups.get(a.group).push(a)}
$('view').append(cardGrid(),el('p','label',tr('Drag to reorder.')),el('div','columns',...[...groups].map(([group,list])=>{
const currencies=new Set(list.map(a=>a.currency)),total=currencies.size===1?money(list.reduce((t,a)=>t+Number(a.balance),0),list[0].currency):'';
const rows=list.map(a=>{const r=button('',()=>accountForm(a),'row');r.append(badge(a.icon,a.color),el('div','what',el('div','',a.name),el('div','label',a.currency)),el('span','money '+(a.balance<0?'bad':''),money(a.balance,a.currency)));return sortable(r,'account',a.id,group)});
return el('div','panel',el('h2','',el('span','',group),el('span','',total)),...rows)})))},
claims(){const pending=claimData.pending,total=pending.filter(t=>t.currency===data.baseCurrency).reduce((s,t)=>s+Number(t.amount),0);
const months=new Map();for(const t of pending){const k=new Date(t.date*1000).toLocaleDateString(undefined,{month:'long',year:'numeric'});if(!months.has(k))months.set(k,[]);months.get(k).push(t)}
const hero=el('div','card hero medium',el('div','label',tr('Waiting to be paid back')),el('div','figure',money(total)));
const panel=([month,list])=>el('div','panel',el('h2','',el('span','',month),el('span','',money(list.reduce((s,t)=>s+Number(t.amount),0),list[0].currency))),...list.map(t=>{const row=recordRow(t);const side=el('div','actions',button(tr('Paid back'),()=>claimForm(t),'primary'),button(tr('Duplicate'),()=>recordForm(t,true)));return el('div','',row,side)}));
$('view').append(el('div','cards',hero),pending.length?el('div','columns',...[...months].map(panel)):el('div','panel empty',tr('Nothing is waiting to be paid back.')));
if(claimData.paid.length){$('view').append(button(tr(state.paid?'Hide paid back':'Show paid back'),()=>{state.paid=!state.paid;draw()},'plain'));if(state.paid)$('view').append(el('div','panel',...claimData.paid.map(t=>recordRow(t))))}},
budgets(){$('tools').append(button(tr('Add budget'),()=>budgetForm(),'primary'));const list=data.budgets.filter(b=>b.ledgerID===ledgerID());
$('view').append(list.length?el('div','columns',...list.map(b=>{const c=find(data.categories,b.categoryID),left=b.limit-b.spent,r=button('',()=>budgetForm(b),'row');const m=el('div','meter'),i=el('i');i.style.width=Math.min(100,b.limit>0?Math.max(0,b.spent/b.limit*100):100)+'%';if(left<0)i.style.background='var(--bad)';m.append(i);
r.append(badge(c?c.icon:'target',c?c.color:'red'),el('div','what',el('div','',(c?c.name:tr('Total budget'))+' · '+tr({week:'Week',month:'Month',year:'Year'}[b.period]||b.period)),m,el('div','label',money(b.spent)+' / '+money(b.limit))),el('span','money '+(left<0?'bad':''),money(Math.abs(left))+' '+tr(left<0?'over budget':'left')));return el('div','panel',r)})):el('div','panel empty',tr('No budgets yet.')))},
categories(){$('tools').append(segmented([['expense',tr('Expense')],['income',tr('Income')]],state.side,s=>{state.side=s;draw()}),button(tr('Add category'),()=>categoryForm(),'primary'));
const all=data.categories.filter(c=>c.kind===state.side),row=(c,group)=>{const r=button('',()=>categoryForm(c),'row'+(c.parentID?' sub':''));r.append(badge(c.icon,c.color,!!c.parentID),el('div','what',el('div','',c.shortName)),el('span','label',tr('Edit')));return sortable(r,'category',c.id,group)};
$('view').append(el('p','label',tr('Drag to reorder.')),el('div','columns',...all.filter(c=>!c.parentID).map(c=>el('div','panel',row(c,'main'),...all.filter(x=>x.parentID===c.id).map(x=>row(x,c.id)),button('+ '+tr('Add subcategory'),()=>categoryForm(null,c),'plain')))))}
};
/* Rows of one group can be dragged into another order. */
let dragged=null;
function sortable(pressed,what,id,group){/* A button can't be dragged in every browser, so it becomes a plain box that answers like one. */
const row=el('div',pressed.className+' pick',...pressed.childNodes);row.tabIndex=0;row.setAttribute('role','button');row.onclick=pressed.onclick;row.onkeydown=e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();row.click()}};row.draggable=true;row.classList.add('drag');row.dataset.id=id;row.dataset.group=group;
row.ondragstart=e=>{dragged={what,id,group};e.dataTransfer.setData('text/plain',id);e.dataTransfer.effectAllowed='move'};
row.ondragover=e=>{if(dragged&&dragged.what===what&&dragged.group===group)e.preventDefault()};
row.ondrop=e=>{e.preventDefault();if(!dragged||dragged.id===id)return;const list=what==='account'?data.accounts.filter(a=>a.group===group):data.categories.filter(c=>c.kind===state.side&&(c.parentID||'main')===group);
const ids=list.map(x=>x.id),from=ids.indexOf(dragged.id),to=ids.indexOf(id);if(from<0||to<0)return;ids.splice(to,0,...ids.splice(from,1));act(()=>call('/api/order',{what,ids}))};
row.ondragend=()=>dragged=null;return row}
function openRow(r){if(r.opens==='record'){const t=data.items.find(x=>x.id===r.id);if(t)recordForm(t)}else if(r.opens==='claim'){state.page='claims';load()}else if(r.opens==='account'){const a=find(data.accounts,r.id);if(a)accountForm(a)}else if(r.opens==='template'){const t=find(data.templates,r.id);if(t)recordForm(t.item,true)}}
"""#

    static let forms = #"""
const form=$('form');
const field=(label,control)=>el('label','field',el('span','label',tr(label)),control);
function input(value,type){const i=el('input');if(type==='money'){i.type='number';i.step='any'}else if(type)i.type=type;i.value=value;return i}
function check(label,on){const c=el('input');c.type='checkbox';c.checked=!!on;return{node:el('label','check',c,tr(label)),box:c}}
function sheet(title,body,save,extra){const error=el('p','error');error.setAttribute('role','alert');
const run=async(go,again)=>{try{await go();if(again)again();else $('dialog').close();await load()}catch(e){error.textContent=problem(e)}};
const left=el('div','left');for(const[label,go,danger]of extra||[])left.append(danger?twice(tr(label),()=>run(go),'danger'):button(tr(label),go));
form.replaceChildren(el('h2','',tr(title)),...body,error,el('div','actions',left,button(tr('Cancel'),()=>$('dialog').close()),el('button','primary',tr('Save'))));
form.onsubmit=e=>{e.preventDefault();run(save)};if(!$('dialog').open)$('dialog').showModal();return run}
/* A new record, a change to one, or a copy of one or of a template. */
function recordForm(t,copy){const editing=t&&!copy?t:null,paid=t&&t.settled;let kind=t?t.kind:'expense',categoryID=t&&t.categoryID||'';
if(editing&&editing.locked){sheet('Edit record',[el('p','',[name(data.categories,t.categoryID),money(t.amount,t.currency),new Date(t.date*1000).toLocaleDateString(),t.note].filter(Boolean).join(' · ')),el('p','label',tr('Settled claims can only be changed on your iPhone.'))],async()=>{},[]);return}
const amount=input(t&&Number(t.amount)?t.amount:'','money');amount.min=0;amount.required=true;amount.className='amount';amount.placeholder='0.00';
const date=input(local(editing?new Date(t.date*1000):new Date()),'datetime-local');date.required=true;
const account=select(data.accounts,(t?t.accountID:data.accountID)||'',tr('None')),to=select(data.accounts,t&&t.toAccountID||'',tr('Choose'));
const payee=input(t?t.payee:'');payee.setAttribute('list','payees');const note=input(t?t.note:''),tags=input(t?t.tags.join(', '):'');tags.setAttribute('list','tagNames');
const ledger=select(data.ledgers,t?t.ledgerID:ledgerID());
const claim=check('To claim',t&&t.claim),noBudget=check('Exclude from budget',t&&t.excludeBudget),noStats=check('Exclude from income/expense',t&&t.excludeStats);
const tabs=el('div'),grid=el('div','grid'),toField=field('To account',to),from=field('Account',account),categoryField=el('div','field',el('span','label',tr('Category')),grid);
const tile=c=>{const b=button('',()=>{categoryID=categoryID===c.id?'':c.id;cats()});b.append(badge(c.icon,c.color),el('span','',c.shortName));b.setAttribute('aria-pressed',c.id===categoryID);return b};
function cats(){const all=data.categories.filter(c=>c.kind===kind),out=[],alone=[];for(const c of all.filter(c=>!c.parentID)){const kids=all.filter(x=>x.parentID===c.id);if(kids.length)out.push(el('div','group',c.shortName),tile(c),...kids.map(tile));else alone.push(tile(c))}
const scroll=grid.scrollTop;grid.replaceChildren(...alone,...out);grid.scrollTop=scroll}
function shape(){tabs.replaceChildren(segmented([['expense',tr('Expense')],['income',tr('Income')],['transfer',tr('Transfer')]],kind,k=>{kind=k;categoryID='';shape()}));
categoryField.hidden=kind==='transfer';toField.hidden=kind!=='transfer';from.firstChild.textContent=tr(kind==='transfer'?'From account':'Account');claim.node.hidden=kind!=='expense'||paid;noBudget.node.hidden=kind!=='expense';noStats.node.hidden=kind==='transfer';cats()}
shape();
const save=()=>call('/api/save',{id:editing?editing.id:null,kind,amount:amount.value,currency:editing?editing.currency:data.baseCurrency,date:new Date(date.value)/1000,ledgerID:ledger.value,accountID:account.value||null,toAccountID:kind==='transfer'?to.value||null:null,categoryID:kind==='transfer'?null:categoryID||null,
payee:payee.value,note:note.value,tags:tags.value.split(',').map(x=>x.trim().replace(/^#/,'')).filter(Boolean),claim:claim.box.checked&&kind==='expense',excludeStats:noStats.box.checked&&kind!=='transfer',excludeBudget:noBudget.box.checked&&kind==='expense'});
const extra=editing?[['Delete',()=>call('/api/delete',[editing.id]),true],['Duplicate',()=>recordForm(editing,true)]]:[];
if(editing&&editing.kind==='expense'&&!paid)extra.push(['Refund',()=>refundForm(editing)]);
if(!editing)extra.push(['Save and add another',()=>run(save,()=>{amount.value='';note.value='';payee.value='';amount.focus()})]);
const run=sheet(editing?'Edit record':'New record',[tabs,field('Amount',amount),categoryField,el('div','pair',from,toField,field('Date',date)),el('div','pair',field('Payee',payee),field('Note',note)),el('div','pair',field('Tags, separated by commas',tags),field('Ledger',ledger)),claim.node,noBudget.node,noStats.node],save,extra);
amount.focus()}
function refundForm(t){const amount=input(t.amount,'money'),account=select(data.accounts,t.accountID||'',tr('None'));sheet('Refund',[field('Amount',amount),field('Account',account)],()=>call('/api/refund',{id:t.id,amount:amount.value,accountID:account.value||null}))}
function claimForm(t){const amount=input(t.amount,'money'),account=select(data.accounts,t.accountID||data.accountID||'',tr('None')),keep=check('Keep the rest waiting',true);
sheet('Paid back',[el('p','label',[name(data.categories,t.categoryID),t.payee,t.note,money(t.amount,t.currency)].filter(Boolean).join(' · ')),field('Amount paid back',amount),field('To account',account),keep.node],()=>call('/api/claim',{id:t.id,received:amount.value,accountID:account.value||null,keep:keep.box.checked}))}
function budgetForm(b){const category=select(data.categories.filter(c=>c.kind==='expense'),'',tr('Total budget')),period=select([{id:'week',name:tr('Week')},{id:'month',name:tr('Month')},{id:'year',name:tr('Year')}],'month'),amount=input(b?b.amount:'','money');amount.required=true;
sheet(b?'Edit budget':'Add budget',b?[field('Budget amount',amount)]:[field('Category',category),field('Period',period),field('Budget amount',amount)],
()=>call('/api/budget',{id:b?b.id:null,ledgerID:b?b.ledgerID:ledgerID(),categoryID:b?b.categoryID||null:category.value||null,period:b?b.period:period.value,amount:amount.value}),
b?[['Delete',()=>call('/api/budget',{id:b.id,delete:true,ledgerID:b.ledgerID,period:b.period,amount:b.amount}),true]]:[])}
const symbols=['fork.knife','cup.and.saucer','wineglass','birthday.cake','takeoutbag.and.cup.and.straw','carrot','cart','bag','tshirt','shoe','gift','creditcard','banknote','building.columns','house','bed.double','sofa','lightbulb','drop','flame','bolt','wifi','phone','iphone','desktopcomputer','tv','gamecontroller','music.note','film','book','graduationcap','briefcase','wrench.and.screwdriver','hammer','scissors','paintbrush','car','bus','tram','airplane','fuelpump','bicycle','figure.walk','dumbbell','sportscourt','cross.case','pills','heart','pawprint','leaf','stroller','person.2','globe','umbrella','camera','ticket','chart.line.uptrend.xyaxis','percent','dollarsign.circle','tag','star','shield','envelope','newspaper'];
const colours=['blue','cyan','teal','mint','green','yellow','orange','red','pink','purple','indigo','brown','gray'];
function looks(icon,colour,more){const state={icon,colour},grid=el('div','grid'),row=el('div','swatches');
const all=[...new Set([icon,...more,...symbols])].filter(Boolean);
function draw(){grid.replaceChildren(...all.map(s=>{const b=button('',()=>{state.icon=s;draw()});b.append(badge(s,state.colour));b.setAttribute('aria-pressed',s===state.icon);b.setAttribute('aria-label',s);return b}));
row.replaceChildren(...colours.map(c=>{const b=button('',()=>{state.colour=c;draw()});b.style.setProperty('--c',color(c));b.setAttribute('aria-pressed',c===state.colour);b.setAttribute('aria-label',c);return b}))}
draw();grid.style.maxHeight='150px';return{state,nodes:[el('div','field',el('span','label',tr('Icon')),grid),el('div','field',el('span','label',tr('Colour')),row)]}}
function accountForm(a){const n=input(a?a.name:'');n.required=true;const type=select(data.accountTypes,a?a.type:'cash'),currency=input(data.baseCurrency),balance=input(a?a.balance:'0','money'),counted=check('Count in net worth',a?a.counted:true);
const look=looks(a?a.icon:'banknote',a?a.color:'teal',data.accounts.map(x=>x.icon));
sheet(a?'Edit account':'Add account',[field('Name',n),el('div','pair',field('Type',type),a?null:field('Currency',currency)),field('Balance now',balance),a?el('p','label',tr('Changing the balance records one adjustment for the difference.')+' '+tr('Deleting an account keeps its records.')):null,counted.node,...look.nodes].filter(Boolean),
()=>call('/api/account',{id:a?a.id:null,name:n.value,type:type.value,currency:a?a.currency:currency.value.trim().toUpperCase(),balance:balance.value,icon:look.state.icon,color:look.state.colour,counted:counted.box.checked}),
a?[['Delete',()=>call('/api/remove',{what:'account',id:a.id}),true]]:[])}
function categoryForm(c,parent){const n=input(c?c.shortName:'');n.required=true;const kind=c?c.kind:parent?parent.kind:state.side;
const under=select(data.categories.filter(x=>x.kind===kind&&!x.parentID).map(x=>({id:x.id,name:x.shortName})),parent?parent.id:'',tr('None (main category)'));
const look=looks(c?c.icon:parent?parent.icon:'tag',c?c.color:parent?parent.color:'blue',data.categories.map(x=>x.icon));
const into=c?select(data.categories.filter(x=>x.kind===kind&&x.id!==c.id&&x.parentID!==c.id),'',tr('Uncategorised')):null;
sheet(c?'Edit category':'Add category',[field('Name',n),c?null:field('Parent category',under),...look.nodes,c?field('Move its records to',into):null].filter(Boolean),
()=>call('/api/category',{id:c?c.id:null,name:n.value,kind,parentID:c?c.parentID||null:under.value||null,icon:look.state.icon,color:look.state.colour}),
c?[['Delete',()=>call('/api/remove',{what:'category',id:c.id,into:into.value||null}),true]]:[])}
$('add').onclick=()=>data&&recordForm(null);
$('ledger').onchange=()=>data&&load();
document.addEventListener('keydown',e=>{if(e.key==='n'&&data&&!$('dialog').open&&!/INPUT|SELECT|TEXTAREA/.test(document.activeElement.tagName)){e.preventDefault();recordForm(null)}});
/* Pick up what changes on the iPhone, but never under an open form, a selection or a drag. */
setInterval(async()=>{if(!token||!data||document.hidden||$('dialog').open||picked.size||dragged||/INPUT|SELECT/.test(document.activeElement.tagName))return;try{const s=await call('/api/stamp');if(s.stamp!==data.stamp||$('error').textContent)load()}catch(e){$('error').textContent=problem(e)}},4000);
$('login').onsubmit=async e=>{e.preventDefault();try{token=(await call('/api/login',{code:$('code').value.trim()})).token;$('loginError').textContent=$('code').value='';$('login').hidden=true;$('app').hidden=false;load()}catch(x){$('loginError').textContent=problem(x)}};
$('code').focus();
"""#
}
