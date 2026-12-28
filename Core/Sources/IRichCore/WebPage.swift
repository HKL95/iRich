enum WebPage {
    /// The whole page in one piece. Everything the user typed is placed with textContent, never as HTML.
    static let html = #"""
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>iRich</title>
<style>
:root{color-scheme:light dark;--bg:#f4f5f7;--card:#fff;--ink:#191919;--soft:#666;--line:#e1e3e8;--in:#257de0;--out:#f47230}
@media(prefers-color-scheme:dark){:root{--bg:#121315;--card:#1c1e21;--ink:#efefef;--soft:#9c9c9c;--line:#33363b;--in:#338ced;--out:#e76624}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.45 system-ui,sans-serif}
header{display:flex;gap:12px;align-items:center;flex-wrap:wrap;padding:16px 24px}h1{font-size:20px;margin:0 auto 0 0}
main{display:grid;grid-template-columns:1fr 300px;gap:20px;padding:0 24px 40px;align-items:start}@media(max-width:900px){main{grid-template-columns:1fr}}
.card{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px;margin-bottom:20px}
input,select,button{font:inherit;color:inherit;background:var(--card);border:1px solid var(--line);border-radius:8px;padding:7px 10px;max-width:100%}
button{cursor:pointer}button.main{background:var(--in);border-color:var(--in);color:#fff}button:focus-visible,input:focus-visible,select:focus-visible{outline:2px solid var(--in);outline-offset:1px}
.scroll{overflow-x:auto}table{width:100%;border-collapse:collapse}th{font-weight:600;text-align:left;color:var(--soft);font-size:13px}th button{border:0;padding:0;background:none}
td,th{padding:8px 10px;border-bottom:1px solid var(--line);vertical-align:top}.num{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}.income{color:var(--in)}
.totals{display:flex;gap:32px;flex-wrap:wrap}.totals b{display:block;font-size:22px;font-variant-numeric:tabular-nums}.soft{color:var(--soft);font-size:13px}
h2{font-size:15px;margin:0 0 10px}.row{display:flex;justify-content:space-between;gap:10px;padding:4px 0}.bar{height:6px;border-radius:3px;background:var(--out);margin-bottom:8px;min-width:2px}
form.edit{display:grid;gap:10px}form.edit label{display:grid;gap:3px;font-size:13px;color:var(--soft)}form.edit input,form.edit select{color:var(--ink);font-size:15px}
#login{max-width:340px;margin:16vh auto;text-align:center}#login input{font-size:26px;letter-spacing:.3em;text-align:center;width:100%;margin:14px 0}.error{color:var(--out);min-height:1.4em}
dialog{border:1px solid var(--line);border-radius:14px;background:var(--card);color:var(--ink);width:min(440px,94vw);padding:20px}dialog::backdrop{background:#0007}.actions{display:flex;gap:8px;justify-content:flex-end;margin-top:6px}
[hidden]{display:none!important}
</style></head><body>
<div id="login" class="card"><h1>iRich</h1><form id="loginForm"><input id="code" inputmode="numeric" maxlength="6" autocomplete="off" aria-label="Code from your iPhone"><button class="main">Open my records</button></form><p class="soft">Enter the code shown on your iPhone. Keep that screen open.</p><p class="error" id="loginError" role="alert"></p></div>
<div id="app" hidden>
<header><h1>iRich</h1><input id="search" type="search" placeholder="Search" aria-label="Search"><select id="ledger" aria-label="Ledger"></select><select id="account" aria-label="Account"></select><input id="month" type="month" aria-label="Month"><button id="allTime">All dates</button><button class="main" id="add">Add record</button></header>
<main><section class="card"><div class="totals"><div><span class="soft">Spent</span><b id="spent"></b></div><div><span class="soft">Income</span><b id="earned"></b></div><div><span class="soft">Records</span><b id="count"></b></div></div><p class="error" id="error" role="alert"></p><div class="scroll"><table><thead><tr id="heads"></tr></thead><tbody id="rows"></tbody></table></div></section>
<aside><div class="card"><h2>Spending by category</h2><div id="cats"></div></div><div class="card"><h2>Accounts</h2><div id="accounts"></div></div></aside></main></div>
<dialog id="dialog"><form class="edit" id="form"><h2 id="formTitle"></h2>
<label>Type<select name="kind"><option value="expense">Expense</option><option value="income">Income</option><option value="transfer">Transfer</option></select></label>
<label>Amount<input name="amount" type="number" step="any" min="0" required></label><label>Date<input name="date" type="datetime-local" required></label>
<label data-for="cat">Category<select name="categoryID"></select></label><label><span id="fromLabel">Account</span><select name="accountID"></select></label><label data-for="to">To account<select name="toAccountID"></select></label>
<label>Payee<input name="payee"></label><label>Note<input name="note"></label><label>Tags, separated by commas<input name="tags"></label><label>Ledger<select name="ledgerID"></select></label>
<p class="error" id="formError" role="alert"></p><div class="actions"><button type="button" id="remove">Delete</button><button type="button" id="cancel">Cancel</button><button class="main">Save</button></div></form></dialog>
<script>
const zh=navigator.language.startsWith('zh')?{"Code from your iPhone":"iPhone 上的代码","Open my records":"打开我的记录","Enter the code shown on your iPhone. Keep that screen open.":"输入 iPhone 上显示的代码，并保持该页面打开。","Search":"搜索","Ledger":"账本","Account":"账户","Month":"月份","All dates":"全部日期","Add record":"记一笔","Spent":"支出","Income":"收入","Records":"记录数","Spending by category":"分类支出","Accounts":"账户","Type":"类型","Expense":"支出","Transfer":"转账","Amount":"金额","Date":"日期","Category":"分类","To account":"转入账户","From account":"转出账户","Payee":"收款方","Note":"备注","Tags, separated by commas":"标签，用逗号分隔","Delete":"删除","Delete for good":"确认删除","Cancel":"取消","Save":"保存","Details":"详情","Uncategorised":"未分类","All ledgers":"全部账本","All accounts":"全部账户","Your iPhone is not answering. Keep the iRich screen open.":"iPhone 没有响应。请保持 iRich 页面打开。","Edit":"编辑","No spending to show.":"没有支出。","None":"无","Edit record":"编辑记录","New record":"新记录","Choose":"请选择"}:{},tr=s=>zh[s]||s;
if(zh.Save){document.documentElement.lang='zh-Hans';const w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);while(w.nextNode()){const n=w.currentNode;if(n.parentNode.tagName!=='SCRIPT')n.data=tr(n.data)}for(const e of document.querySelectorAll('[aria-label],[placeholder]'))for(const a of['aria-label','placeholder'])if(e.hasAttribute(a))e.setAttribute(a,tr(e.getAttribute(a)))}
const $=id=>document.getElementById(id);let token='',data=null,editing=null,sure=false,sort={key:'date',up:false};
const form=$('form'),columns=[['date',tr('Date')],['cat',tr('Category')],['account',tr('Account')],['text',tr('Details')],['amount',tr('Amount')]];
async function call(path,body){const r=await fetch(path,{method:body?'POST':'GET',headers:{'X-iRich-Token':token},body:body?JSON.stringify(body):undefined});const j=await r.json();if(!r.ok){if(r.status===401){$('app').hidden=true;$('login').hidden=false}throw new Error(j.error)}return j}
const money=(v,c)=>{try{return new Intl.NumberFormat(undefined,{style:'currency',currency:c}).format(v)}catch{return v+' '+c}};
const pad=n=>String(n).padStart(2,'0'),local=d=>`${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
function el(tag,text,cls){const e=document.createElement(tag);if(text!=null)e.textContent=text;if(cls)e.className=cls;return e}
function fill(select,list,first){const old=select.value;select.replaceChildren();if(first!=null){const o=el('option',first);o.value='';select.append(o)}for(const x of list){const o=el('option',x.name);o.value=x.id;select.append(o)}if([...select.options].some(o=>o.value===old))select.value=old}
const name=(list,id)=>(list.find(x=>x.id===id)||{}).name||'';
function view(t){return{t,date:t.date,cat:t.kind==='transfer'?tr('Transfer'):name(data.categories,t.categoryID)||tr('Uncategorised'),account:name(data.accounts,t.accountID)+(t.kind==='transfer'?' → '+name(data.accounts,t.toAccountID):''),text:[t.payee,t.note,...t.tags.map(x=>'#'+x)].filter(Boolean).join(' · '),amount:(t.kind==='expense'?-1:1)*Number(t.amount)}}
async function load(){const m=$('month').value;let q='';if(m){const[y,mo]=m.split('-').map(Number);q=`?from=${new Date(y,mo-1,1)/1000}&to=${new Date(y,mo,1)/1000}`}
try{data=await call('/api/data'+q);$('error').textContent='';fill($('ledger'),data.ledgers,tr('All ledgers'));fill($('account'),data.accounts,tr('All accounts'));draw()}catch(e){$('error').textContent=e instanceof TypeError?tr('Your iPhone is not answering. Keep the iRich screen open.'):e.message}}
function draw(){const text=$('search').value.toLowerCase().trim(),ledger=$('ledger').value,account=$('account').value;
const list=data.items.filter(t=>(!ledger||t.ledgerID===ledger)&&(!account||t.accountID===account||t.toAccountID===account)).map(view).filter(v=>!text||(v.cat+' '+v.account+' '+v.text+' '+v.t.amount).toLowerCase().includes(text));
list.sort((a,b)=>(a[sort.key]>b[sort.key]?1:a[sort.key]<b[sort.key]?-1:0)*(sort.up?1:-1));
$('heads').replaceChildren(...columns.map(([k,label])=>{const th=el('th',null,k==='amount'?'num':''),b=el('button',label+(sort.key===k?(sort.up?' ↑':' ↓'):''));b.onclick=()=>{sort={key:k,up:sort.key===k?!sort.up:k!=='date'};draw()};th.append(b);th.ariaSort=sort.key===k?(sort.up?'ascending':'descending'):'none';return th}),el('th'));
$('rows').replaceChildren(...list.map(v=>{const line=el('tr');line.append(el('td',new Date(v.date*1000).toLocaleDateString()),el('td',v.cat),el('td',v.account),el('td',v.text),el('td',money(v.amount,v.t.currency),'num'+(v.t.kind==='income'?' income':'')));const td=el('td');if(!v.t.locked){const b=el('button',tr('Edit'));b.onclick=()=>open_(v.t);td.append(b)}line.append(td);return line}));
let spent=0,earned=0;const cats={};for(const v of list){const s=data.stats[v.t.id];if(!s)continue;const n=Number(s.amount);if(s.income)earned+=n;else{spent+=n;const c=(name(data.categories,s.categoryID)||tr('Uncategorised')).split(' › ')[0];cats[c]=(cats[c]||0)+n}}
$('spent').textContent=money(spent,data.baseCurrency);$('earned').textContent=money(earned,data.baseCurrency);$('count').textContent=list.length;
const top=Object.entries(cats).filter(c=>c[1]>0).sort((a,b)=>b[1]-a[1]).slice(0,10),max=top.length?top[0][1]:1;
$('cats').replaceChildren(...(top.length?top.flatMap(([n,v])=>{const r=el('div',null,'row');r.append(el('span',n),el('span',money(v,data.baseCurrency),'num'));const b=el('div',null,'bar');b.style.width=v/max*100+'%';return[r,b]}):[el('p',tr('No spending to show.'),'soft')]));
$('accounts').replaceChildren(...data.accounts.map(a=>{const r=el('div',null,'row');r.append(el('span',a.name),el('span',money(a.balance,a.currency),'num'));return r}))}
function shape(){const k=form.kind.value;form.querySelector('[data-for=cat]').hidden=k==='transfer';form.querySelector('[data-for=to]').hidden=k!=='transfer';$('fromLabel').textContent=tr(k==='transfer'?'From account':'Account');fill(form.categoryID,data.categories.filter(c=>c.kind===k),tr('None'))}
function open_(t){editing=t;$('formTitle').textContent=tr(t?'Edit record':'New record');$('formError').textContent='';$('remove').hidden=!t;fill(form.accountID,data.accounts,tr('None'));fill(form.toAccountID,data.accounts,tr('Choose'));fill(form.ledgerID,data.ledgers);
form.kind.value=t?t.kind:'expense';shape();form.amount.value=t?t.amount:'';form.date.value=local(t?new Date(t.date*1000):new Date());form.categoryID.value=t&&t.categoryID||'';form.accountID.value=(t?t.accountID:data.accountID)||'';form.toAccountID.value=t&&t.toAccountID||'';form.payee.value=t?t.payee:'';form.note.value=t?t.note:'';form.tags.value=t?t.tags.join(', '):'';form.ledgerID.value=t?t.ledgerID:$('ledger').value||data.ledgerID;$('dialog').showModal()}
form.kind.onchange=shape;form.onsubmit=async e=>{e.preventDefault();const v=n=>form[n].value||null;try{await call('/api/save',{id:editing?editing.id:null,kind:v('kind'),amount:form.amount.value,currency:editing?editing.currency:data.baseCurrency,date:new Date(form.date.value)/1000,ledgerID:v('ledgerID'),accountID:v('accountID'),toAccountID:form.kind.value==='transfer'?v('toAccountID'):null,categoryID:v('categoryID'),payee:form.payee.value,note:form.note.value,tags:form.tags.value.split(',').map(x=>x.trim().replace(/^#/,'')).filter(Boolean)});$('dialog').close();load()}catch(x){$('formError').textContent=x.message}};
$('remove').onclick=async()=>{if(!sure){sure=true;$('remove').textContent=tr('Delete for good');return}try{await call('/api/delete',[editing.id]);$('dialog').close();load()}catch(x){$('formError').textContent=x.message}};
$('dialog').onclose=()=>{sure=false;$('remove').textContent=tr('Delete')};$('cancel').onclick=()=>$('dialog').close();$('add').onclick=()=>open_(null);
$('search').oninput=$('ledger').onchange=$('account').onchange=()=>data&&draw();$('month').onchange=load;$('allTime').onclick=()=>{$('month').value='';load()};
$('loginForm').onsubmit=async e=>{e.preventDefault();try{token=(await call('/api/login',{code:$('code').value.trim()})).token;$('login').hidden=true;$('app').hidden=false;const n=new Date();$('month').value=`${n.getFullYear()}-${pad(n.getMonth()+1)}`;load()}catch(x){$('loginError').textContent=x.message}};
$('code').focus();
</script></body></html>
"""#
}
