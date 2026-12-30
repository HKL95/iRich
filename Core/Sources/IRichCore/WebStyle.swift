import Foundation

/// The look of the computer page, after the iPhone's: rounded cards on a grey page, coloured signs and one accent card.
enum WebStyle {
    static let css = #"""
:root{--accent:#0a84ff;--page:#f2f2f7;--card:#fff;--fill:#f2f2f7;--ink:#111114;--soft:#6e6e76;--line:#e5e5ea;
--blue:#007aff;--cyan:#32ade6;--teal:#30b0c7;--mint:#00c7be;--green:#34c759;--yellow:#e6a800;--orange:#ff9500;--red:#ff3b30;--pink:#ff2d55;--purple:#af52de;--indigo:#5856d6;--brown:#a2845e;--gray:#8e8e93;--good:#1f9d47;--bad:#e0352b}
@media(prefers-color-scheme:dark){:root{--page:#000;--card:#1c1c1e;--fill:#2c2c2e;--ink:#f5f5f7;--soft:#a1a1a8;--line:#38383a;--blue:#0a84ff;--cyan:#64d2ff;--teal:#40c8e0;--mint:#63e6e2;--green:#30d158;--yellow:#ffd60a;--orange:#ff9f0a;--red:#ff453a;--pink:#ff375f;--purple:#bf5af2;--indigo:#5e5ce6;--brown:#ac8e68;--good:#30d158;--bad:#ff6961}}
*{box-sizing:border-box}
[hidden]{display:none!important}
body{margin:0;background:var(--page);color:var(--ink);font:15px/1.4 -apple-system,BlinkMacSystemFont,"SF Pro Text","Segoe UI",Roboto,"PingFang SC","Microsoft YaHei",sans-serif}
button,input,select{font:inherit;color:inherit}
input,select{background:var(--fill);border:1px solid transparent;border-radius:10px;padding:8px 10px;min-width:0}
input:focus,select:focus,button:focus-visible,[tabindex]:focus-visible{outline:2px solid var(--accent);outline-offset:1px}
button{border:0;background:var(--card);border-radius:10px;padding:8px 14px;cursor:pointer}
button:hover{filter:brightness(.96)}
button.primary{background:var(--accent);color:#fff;font-weight:600}
button.plain{background:none;color:var(--accent);padding:4px 8px}
button.danger{color:var(--bad)}
.error{color:var(--bad);margin:0 0 8px}.error:empty{display:none}
.logo{font-weight:800;font-size:24px;letter-spacing:-.02em}
.login{max-width:320px;margin:16vh auto;background:var(--card);padding:28px;border-radius:22px;text-align:center;display:grid;gap:12px}
.login input{font-size:30px;text-align:center;letter-spacing:.3em}
#app{display:grid;grid-template-columns:230px 1fr;min-height:100vh}
aside{position:sticky;top:0;height:100vh;padding:20px 14px;display:flex;flex-direction:column;gap:14px;border-right:1px solid var(--line);background:var(--card)}
aside select{width:100%}
nav{display:flex;flex-direction:column;gap:2px;flex:1;overflow:auto}
nav button{display:flex;align-items:center;gap:10px;background:none;text-align:left;padding:9px 10px}
nav button[aria-current=page]{background:color-mix(in srgb,var(--accent) 14%,transparent);color:var(--accent);font-weight:600}
#add{padding:12px;border-radius:14px}
main{padding:20px 24px 80px;max-width:1240px;width:100%;margin:0 auto;min-width:0}
header{display:flex;flex-wrap:wrap;gap:10px;align-items:center;justify-content:space-between;margin-bottom:14px}
h1{margin:0;font-size:28px;letter-spacing:-.02em}
#tools{display:flex;flex-wrap:wrap;gap:8px;align-items:center}
.seg{display:inline-flex;background:var(--line);border-radius:10px;padding:2px}
.seg button{background:none;border-radius:8px;padding:5px 12px}
.seg button[aria-pressed=true]{background:var(--card);font-weight:600}
.cards{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));grid-auto-rows:minmax(150px,auto);grid-auto-flow:row dense;gap:14px;margin-bottom:18px}
.card{background:var(--card);border-radius:20px;padding:14px 16px;min-width:0;display:flex;flex-direction:column;gap:8px;overflow:hidden}
.card.medium{grid-column:span 2}.card.large{grid-column:span 2;grid-row:span 2}.card.huge{grid-column:span 4;grid-row:span 2}.card.tall{grid-row:span 2}.card.slim{grid-column:span 2}
.card.hero{background:linear-gradient(135deg,color-mix(in srgb,var(--accent),#000 10%),color-mix(in srgb,var(--accent),#000 38%));color:#fff;--soft:rgba(255,255,255,.78);--line:rgba(255,255,255,.25);--fill:rgba(255,255,255,.18)}
.card.hero .bad,.card.hero .good{color:#fff}
.head{display:flex;align-items:center;gap:8px;font-weight:600;min-width:0}
.head .when{margin-left:auto;color:var(--soft);font-weight:400;font-size:13px;white-space:nowrap}
.figure{font-size:30px;font-weight:700;letter-spacing:-.02em;font-variant-numeric:tabular-nums}
.small .figure,.tall .figure{font-size:24px}
.stats{display:flex;flex-wrap:wrap;gap:6px 22px}
.stats b{display:block;font-variant-numeric:tabular-nums}
.label{color:var(--soft);font-size:13px}
.meter{height:7px;border-radius:4px;background:var(--fill);overflow:hidden}
.meter i{display:block;height:100%;border-radius:4px;background:var(--accent)}
.hero .meter i{background:#fff}
.badge{width:34px;height:34px;border-radius:10px;display:inline-grid;place-items:center;flex:none;background:color-mix(in srgb,var(--c,var(--gray)) 16%,transparent);color:var(--c,var(--gray));overflow:hidden;font-size:19px}
.badge.tiny{width:24px;height:24px;border-radius:7px;font-size:13px}
.hero .badge{background:rgba(255,255,255,.2);color:#fff}
.badge img{width:100%;height:100%;object-fit:cover}
.sym{width:56%;height:56%;background:currentColor;-webkit-mask:var(--m) center/contain no-repeat;mask:var(--m) center/contain no-repeat}
.rows{display:flex;flex-direction:column;gap:2px;min-height:0;overflow:auto}
.row{display:flex;align-items:center;gap:10px;padding:5px 4px;border-radius:10px;min-width:0;background:none;text-align:left;width:100%}
button.row:hover,.row.pick:hover{background:var(--fill)}
.hero button.row:hover{background:var(--fill)}
.row .what{flex:1;min-width:0}
.row .what div{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.row .meter{margin-top:3px;height:5px}
.row .money{font-variant-numeric:tabular-nums;white-space:nowrap;font-weight:600}
.row.sub{padding-left:40px}
.good{color:var(--good)}.bad{color:var(--bad)}
.chart{flex:1;min-height:90px;display:flex;flex-direction:column;justify-content:flex-end;gap:4px}
.chart svg{width:100%;display:block;overflow:visible}
.axis{display:flex;justify-content:space-between;color:var(--soft);font-size:12px}
.legend{display:flex;flex-wrap:wrap;gap:4px 12px;font-size:12px;color:var(--soft)}
.legend i{display:inline-block;width:9px;height:9px;border-radius:3px;margin-right:5px}
.ringbox{display:flex;gap:14px;align-items:center;flex-wrap:wrap;min-height:0}
.ringbox svg{width:130px;height:130px;flex:none}
.ringbox .rows{flex:1;min-width:210px;max-height:260px}
.days{display:grid;grid-template-columns:repeat(7,1fr);gap:3px;text-align:center}
.days>div{border-radius:8px;padding:3px 1px;min-width:0;font-size:12px}
.days small{display:block;font-size:10px;line-height:1.2;overflow:hidden;white-space:nowrap}
.map{position:relative;flex:1;min-height:150px}
.map>div{position:absolute;border:2px solid var(--card);border-radius:9px;background:var(--c);color:#fff;font-size:12px;padding:4px 6px;overflow:hidden}
.panel{background:var(--card);border-radius:20px;padding:8px 12px;margin-bottom:14px}
.panel h2{display:flex;justify-content:space-between;gap:10px;font-size:13px;font-weight:600;color:var(--soft);margin:6px 4px}
.columns{display:grid;grid-template-columns:repeat(auto-fill,minmax(340px,1fr));gap:14px;align-items:start}
.columns .panel{margin:0}
.filters{display:flex;flex-wrap:wrap;gap:8px;margin-bottom:12px}
.filters input[type=search]{flex:1;min-width:180px;background:var(--card)}
.filters select{background:var(--card)}
.bulk{position:sticky;top:8px;z-index:2;display:flex;flex-wrap:wrap;gap:8px;align-items:center;background:var(--card);padding:10px 14px;border-radius:16px;margin-bottom:12px;box-shadow:0 6px 24px rgba(0,0,0,.18)}
.empty{color:var(--soft);text-align:center;padding:28px}
dialog{border:0;border-radius:22px;padding:0;background:var(--card);color:var(--ink);width:min(540px,94vw);max-height:92vh;box-shadow:0 20px 60px rgba(0,0,0,.35)}
dialog::backdrop{background:rgba(0,0,0,.4)}
#form{display:grid;gap:12px;padding:20px}
#form h2{margin:0;font-size:20px}
.field{display:grid;gap:4px}
.pair{display:grid;grid-template-columns:1fr 1fr;gap:10px}
.amount{font-size:32px!important;font-weight:700;text-align:right;-moz-appearance:textfield}
.amount::-webkit-inner-spin-button{-webkit-appearance:none}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(74px,1fr));gap:4px;max-height:230px;overflow:auto}
.grid button{background:none;display:flex;flex-direction:column;align-items:center;gap:3px;font-size:12px;padding:6px 2px;line-height:1.2;overflow-wrap:anywhere}
.grid button[aria-pressed=true]{background:color-mix(in srgb,var(--accent) 16%,transparent);font-weight:600}
.group{grid-column:1/-1;font-size:12px;color:var(--soft);margin-top:4px}
.swatches{display:flex;flex-wrap:wrap;gap:6px}
.swatches button{width:28px;height:28px;border-radius:50%;background:var(--c);padding:0}
.swatches button[aria-pressed=true]{box-shadow:0 0 0 2px var(--card),0 0 0 4px var(--c)}
.check{display:flex;gap:8px;align-items:center}
.actions{display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end;align-items:center}
.actions .left{margin-right:auto;display:flex;gap:4px;flex-wrap:wrap}
.drag{cursor:pointer;user-select:none;-webkit-user-select:none}
@media(max-width:1000px){.cards{grid-template-columns:repeat(2,minmax(0,1fr))}.card.huge{grid-column:span 2}}
@media(max-width:700px){#app{display:block}aside{position:static;height:auto;border:0;padding:12px}nav{flex-direction:row;overflow-x:auto}nav button{white-space:nowrap}
#add{position:fixed;right:16px;bottom:16px;z-index:3}main{padding:12px 12px 90px}.cards{gap:10px}.columns{grid-template-columns:1fr}.pair{grid-template-columns:1fr}}
@media(max-width:460px){.cards{grid-template-columns:minmax(0,1fr)}.card{grid-column:auto!important;grid-row:auto!important}}
"""#
}
