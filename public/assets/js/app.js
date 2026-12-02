/* Grand Sirenis Locker App · UI offline-ready, datos siempre desde PHP/MySQL, sin dependencias de CDN. */
(() => {
'use strict';
const STATUSES=['Disponible','Asignado','Sin llave','Dañado','Bloqueado','Ocupado','Revisión'];
const ATTENTION_STATUSES=['Sin llave','Dañado','Bloqueado','Revisión'];
const PAGES={
  dashboard:{title:'Panel de control'},
  lockers:{title:'Inventario de lockers'},
  people:{title:'Colaboradores'},
  history:{title:'Bitácora de movimientos'},
  issues:{title:'Incidencias'},
  settings:{title:'Configuración'},
  profile:{title:'Mi perfil'},
  offboarding:{title:'Salida de personal'}
};
const RANGES=[7,14,30];
const TYPE_META={
  'Asignación':['plus','assign'],
  'Liberación':['key-round','release'],
  'Traslado':['arrow-right-left','transfer'],
  'Estado físico':['wrench','status'],
  'Corrección':['pencil','edit'],
  'Validación':['shield-check','check']
};
const el=id=>document.getElementById(id);
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const norm=v=>String(v??'').toLocaleLowerCase('es').normalize('NFD').replace(/[\u0300-\u036f]/g,'').trim();
const now=()=>{const d=new Date();return [d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-')};
const localKey=d=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');
const fmtDate=v=>{if(!v)return '—';const d=new Date(String(v).slice(0,10)+'T12:00:00');return Number.isNaN(+d)?esc(v):new Intl.DateTimeFormat('es-CO',{dateStyle:'medium'}).format(d)};
const fmtTime=v=>{if(!v)return '—';const d=new Date(String(v));return Number.isNaN(+d)?esc(v):new Intl.DateTimeFormat('es-CO',{dateStyle:'medium',timeStyle:'short'}).format(d)};
const fmtClock=v=>{if(!v)return '—';const d=new Date(String(v));return Number.isNaN(+d)?'—':new Intl.DateTimeFormat('es-CO',{hour:'2-digit',minute:'2-digit'}).format(d)};
const fmtDay=d=>new Intl.DateTimeFormat('es-CO',{day:'2-digit',month:'short'}).format(d);
const nfmt=v=>new Intl.NumberFormat('es-CO').format(v);
const compare=(a,b)=>{const aa=a.id.split('-').map(Number),bb=b.id.split('-').map(Number);return aa[0]-bb[0]||aa[1]-bb[1]};
const csrf=document.querySelector('meta[name="csrf-token"]')?.content||'';
const initialPage=(location.hash||'').slice(1);
const S={lockers:[],movements:[],user:{name:'Responsable',role:'operador',isAdmin:false},page:PAGES[initialPage]?initialPage:'dashboard',filter:'',block:'',search:'',pageNum:1,historySearch:'',loaded:false,installPrompt:null,searchTimer:null,lastFocus:null,activityRange:14,serverTime:'',loadedAt:0,activeTab:'inventario',_lastPage:null,serverStatus:'checking',certificate:null,attention:false,movementStats:null};
let timer;
const API_TIMEOUT=8000;
const STATUS_TIMEOUT=6000;
const channel=('BroadcastChannel' in window)?new BroadcastChannel('sirenis-locker'):null;
function broadcast(msg){if(channel)channel.postMessage(msg)}
function notify(msg,error=false){const x=el('toast');x.textContent=msg;x.classList.toggle('error',error);x.classList.add('show');clearTimeout(timer);timer=setTimeout(()=>x.classList.remove('show'),4100)}
function connection(state){el('connectionBar').hidden=!state}
function announce(text){const region=el('viewStatus');if(!region)return;region.textContent='';setTimeout(()=>{region.textContent=text},40)}
async function request(resource,body,params){const opts={credentials:'same-origin',cache:'no-store',headers:{Accept:'application/json'}};
  if(body){opts.method='POST';opts.headers['Content-Type']='application/json';opts.headers['X-CSRF-Token']=csrf;opts.body=JSON.stringify(body)}
  const controller=new AbortController();const timeout=setTimeout(()=>controller.abort(),API_TIMEOUT);opts.signal=controller.signal;
  let url=`api.php?resource=${encodeURIComponent(resource)}`;
  if(params)Object.keys(params).forEach(k=>{url+=`&${encodeURIComponent(k)}=${encodeURIComponent(params[k])}`});
  let res;
  try{res=await fetch(url,opts)}
  catch(e){connection(true);throw Error(e.name==='AbortError'?'El servidor local no responde. Comprueba que PHP y MySQL estén encendidos.':'No hay conexión con PHP/MySQL. Comprueba que el servidor esté encendido.')}
  finally{clearTimeout(timeout)}
  if(res.status===401){window.location.href='login.php';throw Error('Sesión finalizada. Vuelve a iniciar sesión.')}
  let d;try{d=await res.json()}catch(_){connection(true);throw Error('El servidor local no devolvió una respuesta válida.')}
  if(!res.ok || !d.ok)throw Error(d.message||'No se pudo realizar la operación.');
  connection(false);return d;
}
let loadInFlight=null, loadSeq=0;
async function load(refresh=true,force=false){
  // Una sola petición bootstrap aunque lleguen varios eventos. Tras una escritura,
  // force=true descarta cualquier respuesta en vuelo que leyera el estado anterior.
  if(loadInFlight&&!force)return loadInFlight;
  const seq=++loadSeq;
  loadInFlight=(async()=>{
    const d=await request('bootstrap');
    if(seq!==loadSeq)return; // respuesta obsoleta: otra carga más reciente ya ganó
    S.lockers=d.lockers||[];S.movements=d.movements||[];S.user=d.user||S.user;
    S.serverTime=d.serverTime||'';S.loadedAt=Date.now();S.loaded=true;
    S.historyPage=1;S.historyHasMore=(d.movements||[]).length>=20;
    S.movementStats=null;
  })();
  try{await loadInFlight}finally{if(seq===loadSeq)loadInFlight=null}
  if(refresh){render();playViewEnter()}
}
async function loadHistoryPage(page){
  const d=await request('dashboard',null,{page,limit:20});
  S.movements=(S.movements||[]).concat(d.movements||[]);
  S.historyPage=page;S.historyHasMore=(d.movements||[]).length>=20;
  render();
}
async function loadDashboardStats(force=false){
  if(!force && S.movementStats && S.movementStats.ranges && S.movementStats.ranges[String(S.activityRange)]) return S.movementStats;
  const d=await request('dashboard',null,{stats:1,page:1,limit:1});
  if(d.movementStats) S.movementStats=d.movementStats;
  if(d.serverTime) S.serverTime=d.serverTime;
  return S.movementStats;
}
function playViewEnter(){const view=el('view');if(!view)return;view.classList.remove('view-enter');void view.offsetWidth;view.classList.add('view-enter');clearTimeout(playViewEnter.timer);playViewEnter.timer=setTimeout(()=>view.classList.remove('view-enter'),1200)}
function applyUser(user,emit=true){if(!user||!user.name)return;S.user.name=user.name;if(user.username)S.user.username=user.username;const n=el('topbarUserName');if(n)n.textContent=user.name;const i=el('topbarUserInitial');if(i)i.textContent=String(user.name).trim().charAt(0).toUpperCase()||'?';if(emit)broadcast({type:'user',name:user.name,username:S.user.username})}
window.App={updateUser(user){applyUser(user,true)}};
function count(){const c=Object.fromEntries(STATUSES.map(x=>[x,0]));S.lockers.forEach(l=>c[l.status]=(c[l.status]||0)+1);return {total:S.lockers.length,...c}}
function get(id){return S.lockers.find(l=>l.id===id)}
function available(){return S.lockers.filter(l=>l.status==='Disponible'&&!String(l.name).trim()).sort(compare)}
function allocated(){return S.lockers.filter(l=>l.status==='Asignado').sort(compare)}
function needsAttention(l){return ATTENTION_STATUSES.includes(l.status)}
function attentionLockers(){return S.lockers.filter(needsAttention).sort(compare)}
function blocks(){return [...new Set(S.lockers.map(l=>Number(l.block)))].sort((a,b)=>a-b)}
function issues(){const r=[];
  for(const l of S.lockers){
    if(l.status==='Revisión')r.push({id:l.id,kind:'Estado contradictorio',text:`Origen: ${l.originalStatus||'sin dato'}. Nombre: ${l.name||'no registrado'}. Validar antes de asignar.`});
    if(l.status==='Disponible'&&String(l.name).trim())r.push({id:l.id,kind:'Titular en locker disponible',text:`Figura como disponible y aún tiene a ${l.name}.`});
    if(l.status==='Asignado'&&!String(l.name).trim())r.push({id:l.id,kind:'Asignación incompleta',text:'El locker figura asignado sin colaborador identificable.'});
    if(norm(l.name)==='ocupado')r.push({id:l.id,kind:'Titular sin identificar',text:'En el archivo original figura la palabra «Ocupado» como nombre.'});
    if(Number(l.dateInvalid))r.push({id:l.id,kind:'Fecha no validada',text:`Fecha original: ${l.dateRaw||'sin dato'}. Conservar para verificar con documento.`});
  }
  const names=new Map();for(const l of allocated()){const k=norm(l.name);if(!k)continue;if(!names.has(k))names.set(k,[]);names.get(k).push(l.id)}
  for(const [name,ids] of names){if(ids.length>1)r.push({id:ids[0],kind:'Posible duplicado',text:`${name} figura en los lockers ${ids.join(' y ')}. Comprueba si corresponde a la misma persona.`})}
  return r;
}
function badge(s){return `<span class="pill ${esc(norm(s).replaceAll(' ','-'))}">${esc(s)}</span>`}
const icon=(name,cls='')=>`<svg class="icon ${cls}" aria-hidden="true" focusable="false"><use href="assets/icons/lucide-sprite.svg#${name}"></use></svg>`;
const button=(action,label,cls='btn',id='',iconName='')=>`<button type="button" class="${cls}" data-action="${action}" ${id?`data-id="${esc(id)}"`:''}>${iconName?icon(iconName):''}${label}</button>`;
function pageHeader(title,kicker,desc,actions=''){return `<div class="page-head"><div><span class="kicker">${esc(kicker)}</span><h1 tabindex="-1">${esc(title)}</h1><p class="subtext">${esc(desc)}</p></div><div class="actions">${actions}</div></div>`}

/* ── Indicadores y gráficos ─────────────────────────────────────────────── */
function statCard(label,value,iconName,description,tone,pct=null,small='',action='',actionId='',actionLabel=''){
  const progress=pct===null?'':`<progress class="stat-progress" max="100" value="${Math.max(0,Math.min(100,Math.round(pct)))}" aria-label="${esc(label)}: ${Math.round(pct)}%"></progress>`;
  const body=`<div class="stat-top"><span class="stat-label">${esc(label)}</span><span class="stat-icon tone-${tone}" aria-hidden="true">${icon(iconName)}</span></div><div class="stat-num">${value}${small?`<small>${esc(small)}</small>`:''}</div>${progress}<div class="stat-desc">${esc(description)}</div>`;
  if(action) return `<button type="button" class="stat stat-action tone-${tone}" data-action="${esc(action)}" data-id="${esc(actionId)}" aria-label="${esc(actionLabel||label)}">${body}</button>`;
  return `<article class="stat tone-${tone}">${body}</article>`;
}
function donutChart(){
  const c=count();
  const groups=[
    {label:'Asignados',val:c.Asignado,cls:'is-assigned',legend:'legend-0',filter:'Asignado'},
    {label:'Disponibles',val:c.Disponible,cls:'is-available',legend:'legend-1',filter:'Disponible'},
    {label:'Sin llave',val:c['Sin llave'],cls:'is-nokey',legend:'legend-2',filter:'Sin llave'},
    {label:'Otros estados',val:c.Dañado+c.Bloqueado+c.Ocupado+c.Revisión,cls:'is-other',legend:'legend-3',filter:''}
  ];
  const r=69,C=2*Math.PI*r,total=c.total||1,occupancy=c.total?Math.round(c.Asignado/c.total*100):0;
  let offset=0;
  const segments=groups.map(g=>{if(!g.val)return '';const span=g.val/total*C;const seg=`<circle class="donut-seg ${g.cls}" cx="100" cy="100" r="${r}" fill="none" stroke-dasharray="${span.toFixed(3)} ${(C-span).toFixed(3)}" stroke-dashoffset="${(-offset).toFixed(3)}" transform="rotate(-90 100 100)"><title>${esc(g.label)}: ${g.val} (${Math.round(g.val/total*100)}%)</title></circle>`;offset+=span;return seg}).join('');
  const label=groups.map(g=>`${g.label}: ${g.val}`).join(', ');
  const rows=groups.map(g=>{
    const row=`<span class="legend-dot ${g.legend}" aria-hidden="true"></span><span>${esc(g.label)}</span><span class="legend-value">${nfmt(g.val)}</span><span class="legend-pct">${c.total?Math.round(g.val/c.total*100):0}%</span>`;
    return g.filter
      ? `<button type="button" class="legend-row" data-action="filterStatus" data-id="${esc(g.filter)}" aria-label="Ver ${esc(g.label)}: ${g.val} lockers">${row}</button>`
      : `<button type="button" class="legend-row" data-action="viewIssues" aria-label="Revisar otros estados: ${g.val} lockers">${row}</button>`;
  }).join('');
  return `<div class="donut-layout"><div class="donut-figure"><svg class="donut" viewBox="0 0 200 200" role="img" aria-label="Ocupación del inventario: ${occupancy}%. ${label}. Total: ${c.total} lockers."><circle class="donut-track" cx="100" cy="100" r="${r}" fill="none" stroke-width="18"/>${segments}<text x="100" y="98" text-anchor="middle" class="donut-center-strong">${occupancy}%</text><text x="100" y="119" text-anchor="middle" class="donut-center-caption">OCUPACIÓN</text></svg><p class="donut-foot"><b>${nfmt(c.Asignado)}</b> de ${nfmt(c.total)} lockers asignados</p></div><div class="legend" role="group" aria-label="Distribución por estado">${rows}</div></div>`;
}
function activityData(days){
  const stats=S.movementStats&&S.movementStats.ranges?S.movementStats.ranges[String(days)]:null;
  if(stats) return {series:(stats.series||[]).map(x=>({date:new Date(String(x.date)+'T12:00:00'),count:Number(x.count)||0})),total:Number(stats.total)||0,previous:Number(stats.previousTotal)||0,fromSql:true};
  return {series:[],total:0,previous:0,fromSql:false};
}
function trendTag(current,previous){
  let cls='is-flat',name='trending-up',text='Sin cambios';
  if(current===0&&previous===0){cls='is-flat';name='activity';text='Sin movimientos'}
  else if(previous===0){cls='is-up';name='trending-up';text='Nuevo'}
  else{const delta=Math.round((current-previous)/previous*100);if(delta>0){cls='is-up';name='trending-up';text=`+${delta}%`}else if(delta<0){cls='is-down';name='trending-down';text=`${delta}%`}else{text='0%'}}
  return `<span class="trend ${cls}">${icon(name)}${text}</span>`;
}
function emptyActivity(days){
  return `<div class="empty"><span class="empty-icon">${icon('activity')}</span>No hay movimientos registrados en los últimos ${days} días.<br>La bitácora se construye con las operaciones reales del sistema.</div>`;
}
function activityChart(){
  const days=S.activityRange;
  const data=activityData(days);
  const series=data.series;
  const total=data.total;
  const previous=data.previous;
  const peak=series.reduce((a,b)=>b.count>a.count?b:a,series[0]||{date:new Date(),count:0});
  const note=data.fromSql?' · agregado en MySQL (America/Bogota)':' · cargando agregados';
  const tabs=`<div class="segmented" role="group" aria-label="Rango de actividad">${RANGES.map(n=>`<button type="button" data-action="activityRange" data-id="${n}" aria-pressed="${n===days}">${n} días</button>`).join('')}</div>`;
  const head=`<div class="panel-head"><div class="panel-heading"><span class="panel-icon" aria-hidden="true">${icon('activity')}</span><div><h2>Actividad operativa</h2><p>Movimientos registrados por día${esc(note)}</p></div></div><div class="panel-tools">${tabs}</div></div>`;
  if(!data.fromSql){
    return `<section class="panel">${head}<div class="panel-body"><div class="empty"><span class="empty-icon">${icon('activity')}</span>Cargando agregados de actividad desde MySQL...</div></div></section>`;
  }
  if(!total){
    return `<section class="panel">${head}<div class="panel-body">${emptyActivity(days)}<div class="chart-summary"><span>Periodo: <b>${days} días</b></span>${trendTag(0,previous)}<span>Comparado con los ${days} días anteriores.</span></div></div></section>`;
  }
  const W=720,H=250,pl=38,pr=16,pt=18,pb=32,iw=W-pl-pr,ih=H-pt-pb;
  const top=Math.max(1,...series.map(b=>b.count));
  const step=Math.max(1,Math.ceil(top/4)),maxV=step*4;
  const x=i=>pl+(series.length===1?iw/2:(i*iw)/(series.length-1));
  const y=v=>pt+ih-(v/maxV)*ih;
  const pts=series.map((b,i)=>[x(i),y(b.count)]);
  const line=pts.map((p,i)=>`${i?'L':'M'}${p[0].toFixed(1)} ${p[1].toFixed(1)}`).join(' ');
  const area=`${line} L${x(series.length-1).toFixed(1)} ${(pt+ih).toFixed(1)} L${x(0).toFixed(1)} ${(pt+ih).toFixed(1)} Z`;
  const grid=[0,1,2,3,4].map(n=>{const gy=y(n*step);return `<line class="activity-grid" x1="${pl}" y1="${gy.toFixed(1)}" x2="${W-pr}" y2="${gy.toFixed(1)}"></line><text class="activity-axis" x="${pl-8}" y="${(gy+3.5).toFixed(1)}" text-anchor="end">${n*step}</text>`}).join('');
  const tickEvery=Math.max(1,Math.ceil(series.length/5));
  const xAxis=series.map((b,i)=>`${i%tickEvery===0||i===series.length-1?`<text class="activity-axis" x="${x(i).toFixed(1)}" y="${H-10}" text-anchor="middle">${esc(fmtDay(b.date))}</text>`:''}`).join('');
  const hits=series.map((b,i)=>{const x0=i===0?pl:(x(i-1)+x(i))/2;const x1=i===series.length-1?W-pr:(x(i)+x(i+1))/2;return `<rect class="activity-hit" x="${x0.toFixed(1)}" y="${pt}" width="${Math.max(1,x1-x0).toFixed(1)}" height="${ih}" data-chart-day="${localKey(b.date)}" data-label="${esc(fmtDay(b.date))}" data-value="${b.count}"></rect>`}).join('');
  const dots=series.map((b,i)=>b.count?`<circle class="activity-dot" cx="${x(i).toFixed(1)}" cy="${y(b.count).toFixed(1)}" r="3.4"></circle>`:'').join('');
  const aria=`Actividad de los últimos ${days} días: ${total} movimientos. ${series.map(b=>`${fmtDay(b.date)}: ${b.count}`).join('. ')}.`;
  return `<section class="panel">${head}<div class="panel-body"><div class="chart-stage"><div class="chart-tip" aria-hidden="true"></div><svg class="activity-svg" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(aria)}"><defs><linearGradient id="activity-fill" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stop-color="#A5832E" stop-opacity="0.3"></stop><stop offset="100%" stop-color="#A5832E" stop-opacity="0"></stop></linearGradient></defs>${grid}${xAxis}<path class="activity-area" d="${area}"></path><path class="activity-line" d="${line}"></path>${hits}${dots}</svg></div><div class="chart-summary"><span><b>${nfmt(total)}</b> movimientos en ${days} días</span>${trendTag(total,previous)}<span>Promedio <b>${(total/days).toFixed(1)}</b>/día</span><span>Día con más actividad: <b>${esc(fmtDay(peak.date))}</b> (${peak.count})</span></div></div></section>`;
}
function blockChart(){
  const list=blocks();
  if(!list.length)return `<div class="empty"><span class="empty-icon">${icon('boxes')}</span>No hay bloques registrados.</div>`;
  return `<div class="block-list" role="list" aria-label="Ocupación por bloque">${list.map(b=>{
    const ls=S.lockers.filter(l=>Number(l.block)===b);
    const assigned=ls.filter(l=>l.status==='Asignado').length;
    const avail=ls.filter(l=>l.status==='Disponible').length;
    const other=ls.length-assigned-avail;
    const pct=v=>ls.length?v/ls.length*100:0;
    const a=pct(assigned),v=pct(avail),o=pct(other);
    const bar=`<svg class="block-bar" viewBox="0 0 100 9" preserveAspectRatio="none" aria-hidden="true" focusable="false"><title>Bloque ${b}: ${assigned} asignados, ${avail} disponibles, ${other} en otros estados</title><rect class="bar-assigned" x="0" y="0" width="${a.toFixed(2)}" height="9"></rect><rect class="bar-available" x="${a.toFixed(2)}" y="0" width="${v.toFixed(2)}" height="9"></rect><rect class="bar-other" x="${(a+v).toFixed(2)}" y="0" width="${o.toFixed(2)}" height="9"></rect></svg>`;
    return `<button type="button" class="block-btn" data-action="block" data-id="${b}" role="listitem" aria-label="Bloque ${b}: ${assigned} asignados, ${avail} disponibles, ${other} en otros estados. Filtrar inventario."><span class="block-row"><span class="block-label">Bloque ${b}</span><span class="block-track" aria-hidden="true">${bar}</span><span class="block-metrics"><b>${assigned}</b>/${ls.length}</span><span class="block-pct">${Math.round(a)}%</span></span></button>`;
  }).join('')}</div><p class="block-caption">Azul: asignados · Verde: disponibles · Ocre: requieren atención. Selecciona un bloque para filtrar el inventario.</p>`;
}
function feed(){
  if(!S.movements.length)return `<div class="empty"><span class="empty-icon">${icon('history')}</span>Aún no hay movimientos registrados en MySQL.<br>La bitácora se construye con las operaciones reales del sistema.<div class="empty-action">${button('assign','Registrar primera asignación','btn btn-sm','','plus')}</div></div>`;
  return `<div class="feed">${S.movements.slice(0,5).map(e=>{const meta=TYPE_META[e.type]||['history',''];
    return `<article class="feed-item"><span class="feed-icon tone-${meta[1]}" aria-hidden="true">${icon(meta[0])}</span><div class="feed-copy"><b>${esc(e.type)} · ${esc(e.locker)}</b><p>${esc(e.person||e.description||'Movimiento registrado')}</p></div><time class="feed-time" datetime="${esc(e.at)}">${fmtTime(e.at)}</time></article>`}).join('')}</div>`;
}

/* ── Vista principal ─────────────────────────────────────────────────────── */
function dashboardHero(actions){
  const hour=new Date().getHours();
  const greet=hour<12?'Buenos días':hour<19?'Buenas tardes':'Buenas noches';
  const first=String(S.user.name||'Responsable').split(' ')[0];
  return `<section class="dash-hero"><div class="dash-hero-copy"><span class="dash-hero-kicker">${esc(greet)}, ${esc(first)}</span><h1 tabindex="-1">Panel de control</h1><p>Supervisa la ocupación, la actividad y las operaciones del inventario en tiempo real.</p></div><div class="dash-hero-actions">${actions}</div></section>`;
}
function dashboard(){
  const c=count();
  const attention=ATTENTION_STATUSES.reduce((a,s)=>a+(c[s]||0),0);
  const list=blocks();
  const pct=v=>c.total?v/c.total*100:0;
  const occupancy=c.total?Math.round(c.Asignado/c.total*100):0;
  const issueList=issues();
  const updated=S.serverTime?fmtClock(S.serverTime):fmtClock(new Date().toISOString());
  const movementTotal=S.movementStats?Number(S.movementStats.total)||0:null;
  const actions=`<button type="button" class="btn" data-action="refresh">${icon('refresh-cw')} Actualizar</button>${button('assign','Asignar locker','btn btn-primary','','plus')}${S.user.isAdmin?`<button type="button" class="btn" data-action="exportBackup" title="Exportación operativa, no sustituye respaldo completo de MariaDB">${icon('download')} Exportación operativa JSON</button>`:''}`;
  return `${dashboardHero(actions)}
  <div class="dash-meta"><span><strong>${nfmt(c.total)}</strong> lockers</span><span><strong>${list.length}</strong> bloques</span><span>Ocupación <strong>${occupancy}%</strong></span><span class="dash-meta-live"><span class="status-dot" aria-hidden="true"></span>Datos desde MySQL · ${esc(updated)}</span></div>
  <section class="stats" aria-label="Indicadores del inventario">
    ${statCard('Total de lockers',nfmt(c.total),'boxes','Inventario completo','blue',null,'','viewLockers','','Ver todos los lockers en Gestión de lockers')}
    ${statCard('Asignados',nfmt(c.Asignado),'users',`${occupancy}% del inventario`,'blue',pct(c.Asignado),'','filterStatus','Asignado','Ver lockers asignados')}
    ${statCard('Disponibles',nfmt(c.Disponible),'key-round','Listos para asignar','teal',pct(c.Disponible),'','viewAvailable','','Ver lockers disponibles')}
    ${statCard('Ocupación',occupancy,'gauge','Asignados sobre el total','gold',null,'%','filterStatus','Asignado','Ver lockers asignados desde ocupación')}
    ${statCard('Requieren atención',nfmt(attention),'triangle-alert','No asignables por ahora','amber',pct(attention),'','toggleAttention','','Abrir lockers que requieren atención')}
    ${statCard('Movimientos',movementTotal===null?'…':nfmt(movementTotal),'history',movementTotal===null?'Calculando total real en MySQL':'Total real en bitácora','navy',null,'','viewHistory','','Abrir bitácora de movimientos')}
  </section>
  <div class="dash-grid">
    <section class="panel"><div class="panel-head"><div class="panel-heading"><span class="panel-icon" aria-hidden="true">${icon('chart-column')}</span><div><h2>Ocupación del inventario</h2><p>Distribución real por estado</p></div></div>${button('viewLockers','Ver inventario','btn btn-sm','','boxes')}</div><div class="panel-body">${donutChart()}</div></section>
    ${activityChart()}
  </div>
  <div class="dash-grid-split">
    <section class="panel"><div class="panel-head"><div class="panel-heading"><span class="panel-icon" aria-hidden="true">${icon('boxes')}</span><div><h2>Ocupación por bloque</h2><p>${list.length} bloques · según inventario</p></div></div><span class="pill">${c.total} unidades</span></div><div class="panel-body">${blockChart()}</div></section>
    <div class="dash-stack">
      <section class="panel"><div class="panel-head"><div class="panel-heading"><span class="panel-icon" aria-hidden="true">${icon('sparkles')}</span><div><h2>Acciones rápidas</h2><p>Gestión cotidiana en pocos pasos</p></div></div></div><div class="panel-body"><div class="quick-grid">
        <button type="button" class="quick-card" data-action="assign"><span class="quick-icon" aria-hidden="true">${icon('plus')}</span><span class="quick-copy"><b>Asignar locker</b><small>Nuevo colaborador</small></span>${icon('arrow-up-right','quick-arrow')}</button>
        <button type="button" class="quick-card" data-action="release"><span class="quick-icon" aria-hidden="true">${icon('key-round')}</span><span class="quick-copy"><b>Liberar locker</b><small>Salida o renuncia</small></span>${icon('arrow-up-right','quick-arrow')}</button>
        <button type="button" class="quick-card" data-action="transfer"><span class="quick-icon" aria-hidden="true">${icon('arrow-right-left')}</span><span class="quick-copy"><b>Trasladar persona</b><small>Cambio de casillero</small></span>${icon('arrow-up-right','quick-arrow')}</button>
        <button type="button" class="quick-card" data-action="status"><span class="quick-icon" aria-hidden="true">${icon('wrench')}</span><span class="quick-copy"><b>Estado físico</b><small>Daños, llaves o bloqueo</small></span>${icon('arrow-up-right','quick-arrow')}</button>
        <button type="button" class="quick-card quick-card--wide" data-action="viewAvailable"><span class="quick-icon" aria-hidden="true">${icon('search')}</span><span class="quick-copy"><b>Ver disponibilidad</b><small>${nfmt(c.Disponible)} lockers libres</small></span>${icon('arrow-up-right','quick-arrow')}</button>
      </div>${issueList.length?`<div class="notice">${icon('triangle-alert')} <strong>${issueList.length} incidencias de datos</strong> detectadas. ${button('viewIssues','Revisar','btn btn-sm','','arrow-right')}</div>`:`<div class="notice success">${icon('circle-check')} Datos sin incidencias detectadas.</div>`}</div></section>
      <section class="panel"><div class="panel-head"><div class="panel-heading"><span class="panel-icon" aria-hidden="true">${icon('history')}</span><div><h2>Movimientos recientes</h2><p>Últimas operaciones con responsable</p></div></div>${button('viewHistory','Ver todos','btn btn-sm','','arrow-right')}</div><div class="panel-body panel-body-flush">${feed()}</div></section>
    </div>
  </div>`;
}
function filterControls(type='lockers'){
  const list=blocks();
  const search=type==='history'?S.historySearch:S.search;
  const placeholder=type==='history'?'Buscar locker, fecha, movimiento…':type==='people'?'Buscar colaborador, departamento…':S.attention?'Buscar por número de locker…':'Buscar locker, colaborador, departamento…';
  const clear=`<button type="button" class="search-clear" data-action="clearSearch" aria-label="Limpiar búsqueda"${String(search).trim()?'':' hidden'}>${icon('x')}</button>`;
  const statuses=S.attention?ATTENTION_STATUSES:STATUSES;
  return `<div class="table-tools"><div class="search-wrap"><span aria-hidden="true">${icon('search')}</span><input type="search" id="${type==='history'?'historySearch':'searchInput'}" value="${esc(search)}" autocomplete="off" placeholder="${placeholder}" aria-label="Buscar">${clear}</div>${type==='lockers'?`<select class="filter-select" id="blockFilter" aria-label="Filtrar bloque"><option value="">Todos los bloques</option>${list.map(b=>`<option value="${b}" ${String(S.block)===String(b)?'selected':''}>Bloque ${b}</option>`).join('')}</select><select class="filter-select" id="statusFilter" aria-label="Filtrar estado"><option value="">Todos los estados</option>${statuses.map(s=>`<option ${S.filter===s?'selected':''} value="${esc(s)}">${esc(s)}</option>`).join('')}</select>`:''}</div>`;
}
function pager(total,per){const pages=Math.max(1,Math.ceil(total/per));S.pageNum=Math.min(S.pageNum,pages);return `<div class="pagination"><span>${nfmt(total)} resultados · Página ${S.pageNum} de ${pages}</span><div class="actions"><button class="btn btn-sm" data-action="prev" ${S.pageNum===1?'disabled':''}>${icon('chevron-left')} Anterior</button><button class="btn btn-sm" data-action="next" ${S.pageNum===pages?'disabled':''}>Siguiente ${icon('chevron-right')}</button></div></div>`}
function attentionSummary(list){
  return ATTENTION_STATUSES.map(status=>({status,count:list.filter(l=>l.status===status).length})).filter(x=>x.count>0);
}
function tableLockers(noHeader=false){
  const base=S.attention?attentionLockers():S.lockers;
  const list=base.filter(l=>(!S.filter||l.status===S.filter)&&(!S.block||String(l.block)===String(S.block))&&(!S.search||norm([l.id,l.name,l.department,l.status].join(' ')).includes(norm(S.search)))).sort(compare);
  const per=16;S.pageNum=Math.min(S.pageNum,Math.max(1,Math.ceil(list.length/per)));
  const show=list.slice((S.pageNum-1)*per,S.pageNum*per);
  const total=attentionLockers().length;
  const summary=attentionSummary(base);
  const summaryHtml=S.attention?`<div class="attention-summary" aria-label="Resumen por condición">${summary.length?summary.map(x=>`<span class="attention-chip">${badge(x.status)} <b>${nfmt(x.count)}</b></span>`).join(''):'<span class="attention-chip">Sin lockers pendientes</span>'}</div>`:'';
  const head=noHeader?'':`${pageHeader('Inventario de lockers','Control de casilleros','Consulta disponibilidad y administra los 13 bloques.',button('exportInventory','Exportar Excel','btn','','download')+button('assign','Asignar locker','btn btn-primary','','plus'))}`;
  const attentionBar=S.attention?`<section class="attention-panel"><div class="attention-panel-head"><div><span class="kicker">Requieren atención</span><h2>${nfmt(list.length)} locker${list.length===1?'':'s'} con intervención</h2><p>Sin llave, dañados, bloqueados o en revisión. Usa “Gestionar” para abrir el flujo existente.</p></div><button type="button" class="btn" data-action="toggleAttention" data-id="off">${icon('x')} Ver inventario completo</button></div>${summaryHtml}</section>`:'';
  const thead=S.attention
    ?'<tr><th scope="col">Locker</th><th scope="col">Bloque</th><th scope="col">Estado actual</th><th scope="col">Condición</th><th scope="col">Acción</th></tr>'
    :'<tr><th scope="col">Locker</th><th scope="col">Estado</th><th scope="col">Colaborador</th><th scope="col">Departamento</th><th scope="col">Fecha de entrega</th><th scope="col">Acción</th></tr>';
  const rows=show.length?show.map(l=>S.attention
    ?`<tr><td data-label="Locker"><strong>${esc(l.id)}</strong></td><td data-label="Bloque">Bloque ${esc(l.block)}</td><td data-label="Estado actual">${badge(l.status)}</td><td data-label="Condición">${esc(l.condition||l.originalStatus||'—')}</td><td data-label="Acción">${button('detail','Gestionar','table-btn',l.id,'arrow-right')}</td></tr>`
    :`<tr><td data-label="Locker"><strong>${esc(l.id)}</strong></td><td data-label="Estado">${badge(l.status)}</td><td data-label="Colaborador">${l.name?esc(l.name):'<span class="muted">Sin asignar</span>'}</td><td data-label="Departamento">${esc(l.department||'—')}</td><td data-label="Fecha de entrega">${fmtDate(l.date||'')}</td><td data-label="Acción">${button('detail','Gestionar','table-btn',l.id,'arrow-right')}</td></tr>`
  ).join(''):`<tr><td colspan="${S.attention?5:6}"><div class="empty"><span class="empty-icon">${icon(S.attention?'circle-check':'box')}</span>${S.attention?'No hay lockers que requieran atención con estos filtros.':'No hay lockers con estos filtros.'}</div></td></tr>`;
  return `${head}${filterControls()}${attentionBar}<section class="table-wrap"><div class="table-scroll"><table><caption class="sr-only">${S.attention?'Lockers que requieren atención':'Inventario de lockers'}</caption><thead>${thead}</thead><tbody>${rows}</tbody></table></div>${pager(list.length,per)}</section>`;
}
function tablePeople(noHeader=false){
  const list=allocated().filter(l=>!S.search||norm([l.id,l.name,l.department,l.supervisor].join(' ')).includes(norm(S.search)));
  const per=16;S.pageNum=Math.min(S.pageNum,Math.max(1,Math.ceil(list.length/per)));
  const show=list.slice((S.pageNum-1)*per,S.pageNum*per);
  const head=noHeader?'':`${pageHeader('Colaboradores','Personal asignado','Consulta rápidamente el locker de cada colaborador.',button('assign','Nueva asignación','btn btn-primary','','plus'))}${filterControls('people')}`;
  return `${head}<section class="table-wrap"><div class="table-scroll"><table><caption class="sr-only">Colaboradores con locker asignado</caption><thead><tr><th scope="col">Colaborador</th><th scope="col">Departamento</th><th scope="col">Jefe inmediato</th><th scope="col">Locker</th><th scope="col">Acción</th></tr></thead><tbody>${show.length?show.map(l=>`<tr><td data-label="Colaborador"><strong>${esc(l.name||'Pendiente')}</strong></td><td data-label="Departamento">${esc(l.department||'—')}</td><td data-label="Jefe inmediato">${esc(l.supervisor||'—')}</td><td data-label="Locker"><strong>${esc(l.id)}</strong></td><td data-label="Acción">${button('detail','Gestionar','table-btn',l.id,'arrow-right')}</td></tr>`).join(''):`<tr><td colspan="5"><div class="empty"><span class="empty-icon">${icon('users')}</span>No se encontraron colaboradores.</div></td></tr>`}</tbody></table></div>${pager(list.length,per)}</section>`;
}
function lockersManagement(){
  const active=S.activeTab==='inventario'?'inventario':'colaboradores';
  const attentionTotal=attentionLockers().length;
  const tabs=[{key:'inventario',label:'Inventario',icon:'boxes'},{key:'colaboradores',label:'Colaboradores',icon:'users'}];
  const tabHtml=tabs.map(t=>`<button type="button" class="gestion-tab${active===t.key?' is-active':''}" data-action="gestionTab" data-id="${t.key}">${icon(t.icon)} ${t.label}</button>`).join('');
  const total=S.lockers.length;
  const free=S.lockers.filter(l=>l.status==='Disponible').length;
  const busy=total-free;
  return `<div class="lockers-page">
    <header class="page-hero page-hero--navy lockers-hero">
      <div class="page-hero-copy">
        <span class="kicker">Control de casilleros</span>
        <h1 tabindex="-1">Gestión de lockers</h1>
        <p class="subtext">Administra el inventario de lockers y los colaboradores asignados desde una sola sección.</p>
        <div class="page-hero-chips">
          <span class="page-chip">${icon('boxes')} ${nfmt(total)} lockers</span>
          <span class="page-chip page-chip--success">${icon('circle-check')} ${nfmt(free)} disponibles</span>
          <span class="page-chip page-chip--warn">${icon('users')} ${nfmt(busy)} no disponibles</span>
        </div>
      </div>
      <div class="page-hero-actions">${button('toggleAttention',`Requieren atención${attentionTotal?` (${nfmt(attentionTotal)})`:''}`,`btn${S.attention?' btn-primary':''}`,'','triangle-alert')}${button('exportInventory','Exportar Excel','btn','','download')}${button('assign','Asignar locker','btn btn-primary','','plus')}</div>
    </header>
    <div class="gestion-tabs" role="tablist" aria-label="Sección de gestión">${tabHtml}</div>
    ${active==='inventario'?tableLockers(true):tablePeople(true)}
  </div>`;
}
function movementsPage(){
  const filtered=S.movements.filter(e=>!S.historySearch||norm([e.type,e.locker,e.person,e.description,e.by,e.at].join(' ')).includes(norm(S.historySearch)));
  const per=45;S.pageNum=Math.min(S.pageNum,Math.max(1,Math.ceil(filtered.length/per)));
  const show=filtered.slice((S.pageNum-1)*per,S.pageNum*per);
  const typeIcons={'Asignación':'user-plus','Liberación':'user','Traslado':'arrow-right','Estado físico':'wrench','Corrección':'pencil','Validación':'check'};
  return `<div class="history-page">
    <header class="page-hero page-hero--navy history-hero">
      <div class="page-hero-copy">
        <span class="kicker">Trazabilidad</span>
        <h1 tabindex="-1">Bitácora de movimientos</h1>
        <p class="subtext">Cada movimiento nuevo queda almacenado en MySQL con su responsable y fecha.</p>
        <div class="page-hero-chips">
          <span class="page-chip">${icon('history')} ${nfmt(S.movements.length)} registros</span>
          <span class="page-chip">${icon('search')} ${nfmt(filtered.length)} coincidencias</span>
          <span class="page-chip">${icon('clock')} Más recientes primero</span>
        </div>
      </div>
      <div class="page-hero-actions">${button('exportHistory','Exportar Excel','btn btn-primary','','download')}</div>
    </header>
    <section class="page-toolbar">${filterControls('history')}</section>
    <section class="history-panel">
      <div class="panel-head">
        <div class="panel-heading">
          <span class="panel-icon" aria-hidden="true">${icon('history')}</span>
          <div><h2>Actividad registrada</h2><p>${nfmt(filtered.length)} movimientos coinciden con la búsqueda actual.</p></div>
        </div>
      </div>
      ${show.length?`<div class="history-list">${show.map(e=>`<article class="history-item"><span class="history-item-icon" aria-hidden="true">${icon(typeIcons[e.type]||'history')}</span><div class="history-item-body"><div class="history-item-top"><h3>${esc(e.type)}</h3><span class="history-locker">${esc(e.locker)}</span></div><p>${esc(e.description)}</p><small>${icon('clock')} ${fmtTime(e.at)} <span class="history-dot" aria-hidden="true"></span> Responsable: ${esc(e.by)}</small></div></article>`).join('')}</div>`:`<div class="empty"><span class="empty-icon">${icon('history')}</span>No hay movimientos que coincidan con esta búsqueda.<br>Los registros históricos previos al sistema no se inventan.</div>`}${S.historyHasMore?`<div class="history-more">${button('historyMore','Cargar 20 más','btn btn-sm','','chevron-down')}</div>`:''}${pager(filtered.length,per)}
    </section>
    <p class="subtext history-note">Los movimientos se cargan por páginas de 20. La exportación Excel incluye los registros actuales; si el historial supera 10 000 movimientos, deberá exportarse por periodos.</p>
  </div>`;
}
function issuesPage(){
  const list=issues();
  return `${pageHeader('Incidencias','Calidad de datos','Revisa casos dudosos antes de permitir una nueva asignación.',button('viewLockers','Ver inventario','btn','','boxes'))}<section class="table-wrap"><div class="panel-head"><div><h2>${list.length} observaciones activas</h2><p>Inconsistencias heredadas del documento o detectadas en los registros</p></div></div>${list.length?list.map(i=>`<div class="issue-item"><div class="issue-icon" aria-hidden="true">${icon('triangle-alert')}</div><div><b>${esc(i.kind)} · Locker ${esc(i.id)}</b><p>${esc(i.text)}</p></div>${button('detail','Revisar','btn btn-sm',i.id,'arrow-right')}</div>`).join(''):'<div class="empty"><span class="empty-icon">' + icon('circle-check') + '</span>No hay incidencias detectadas.</div>'}</section>`;
}
function settingsView(){
  if(!window.Settings) return '<div class="error-splash"><h2>Configuración no disponible</h2><p>El módulo de configuración no se cargó.</p></div>';
  return window.Settings.template();
}
function profileView(){
  if(!window.Profile) return '<div class="error-splash"><h2>Perfil no disponible</h2><p>El módulo de perfil no se cargó.</p></div>';
  return '<div class="profile-loading">Cargando perfil…</div>';
}
function offboardingView(){
  return `<section class="offboarding-page">
    <header class="offboarding-hero">
      <div class="offboarding-hero-copy">
        <span class="kicker">Proceso administrativo</span>
        <h1 tabindex="-1">Salida de personal</h1>
        <p class="subtext">Libera los lockers de un colaborador que deja la empresa. La operación queda registrada en el historial y no elimina movimientos anteriores.</p>
      </div>
      <span class="offboarding-hero-badge" aria-hidden="true">${icon('user','icon-lg')}<small>Recursos humanos</small></span>
    </header>

    <ol class="offboarding-steps" aria-label="Pasos del proceso">
      <li class="is-active"><span class="offboarding-step-num">1</span><span class="offboarding-step-copy"><strong>Buscar</strong><small>Localiza al colaborador</small></span></li>
      <li><span class="offboarding-step-num">2</span><span class="offboarding-step-copy"><strong>Revisar</strong><small>Verifica sus lockers</small></span></li>
      <li><span class="offboarding-step-num">3</span><span class="offboarding-step-copy"><strong>Confirmar</strong><small>Libera y genera informe</small></span></li>
    </ol>

    <section class="offboarding-card">
      <header class="offboarding-card-head">
        <span class="offboarding-card-icon tone-gold" aria-hidden="true">${icon('search')}</span>
        <div>
          <h2>Buscar colaborador</h2>
          <p>Escribe el nombre completo o parte de él. La búsqueda ignora acentos y mayúsculas.</p>
        </div>
      </header>
      <div class="offboarding-card-body">
        <div class="offboarding-search">
          <label class="offboarding-label" for="offboardingQuery">Nombre del colaborador</label>
          <div class="offboarding-search-row">
            <div class="search-wrap offboarding-search-field">
              ${icon('search')}
              <input id="offboardingQuery" type="search" placeholder="Ej. María Fernanda López" autocomplete="off">
            </div>
            <button type="button" class="btn btn-primary" data-action="offboarding-search">${icon('search')} Buscar</button>
          </div>
        </div>
        <div class="results-list hidden" id="offboardingResults"></div>
      </div>
    </section>

    <section class="offboarding-card offboarding-preview hidden" id="offboardingPreview">
      <header class="offboarding-card-head">
        <span class="offboarding-card-icon tone-teal" aria-hidden="true">${icon('check')}</span>
        <div>
          <h2>Lockers encontrados</h2>
          <p>Revisa la información del colaborador antes de continuar.</p>
        </div>
      </header>
      <div class="offboarding-card-body">
        <div class="offboarding-person">
          <span class="offboarding-avatar" aria-hidden="true">${icon('user')}</span>
          <div class="offboarding-person-copy">
            <strong id="offboardingPersonName"></strong>
            <span>Colaborador seleccionado</span>
            <small id="offboardingPersonMeta"></small>
          </div>
          <span class="offboarding-count">Lockers <b id="offboardingLockerCount">0</b></span>
        </div>
        <div class="offboarding-locker-list" id="offboardingLockerList"></div>
      </div>
    </section>

    <section class="offboarding-card offboarding-process hidden" id="offboardingProcess">
      <header class="offboarding-card-head">
        <span class="offboarding-card-icon tone-amber" aria-hidden="true">${icon('triangle-alert')}</span>
        <div>
          <h2>Confirmar liberación</h2>
          <p>Esta acción deja los lockers disponibles y no se puede deshacer.</p>
        </div>
      </header>
      <div class="offboarding-card-body">
        <input type="hidden" id="offboardingLockerIds" value="">
        <div class="offboarding-form-grid">
          <div>
            <label class="offboarding-label" for="offboardingReason">Motivo de salida</label>
            <select id="offboardingReason" class="offboarding-input"><option value="">Selecciona el motivo</option><option>Salida del hotel</option><option>Renuncia</option><option>Fin de contrato</option><option>Cambio de locker</option><option>Otro</option></select>
          </div>
          <div>
            <label class="offboarding-label" for="offboardingNotes">Observaciones</label>
            <textarea id="offboardingNotes" class="offboarding-input" rows="3" placeholder="Detalles adicionales (opcional)"></textarea>
          </div>
        </div>
        <div class="offboarding-warning">¿Seguro que deseas liberar los lockers de <strong id="offboardingPersonName2"></strong>?</div>
        <div class="offboarding-summary">
          <div class="offboarding-summary-item"><span>Proceso</span><strong>Salida de personal</strong></div>
          <div class="offboarding-summary-item"><span>Lockers a liberar</span><strong id="offboardingLockerCount2">0</strong></div>
        </div>
        <div class="offboarding-actions">
          <button type="button" class="btn btn-primary" data-action="offboarding-confirm">${icon('check')} Confirmar liberación</button>
          <button type="button" class="btn" data-action="offboarding-cancel">Cancelar</button>
        </div>
      </div>
    </section>

    <section class="offboarding-result hidden" id="offboardingResult"></section>
  </section>`;
}
function render(){
  if(!S.loaded)return;
  document.querySelectorAll('[data-page]').forEach(n=>{
    const active=n.dataset.page===S.page||(n.dataset.page==='lockers'&&(S.page==='lockers'||S.page==='people'));
    n.classList.toggle('active',active);
    if(active)n.setAttribute('aria-current','page');else n.removeAttribute('aria-current');
  });
  const issueCount=issues().length;
  const issueBadge=el('issueBadge');if(issueBadge)issueBadge.textContent=issueCount||'';
  const notifBadge=el('notifBadge');
  if(notifBadge){notifBadge.textContent=issueCount||'';notifBadge.hidden=!issueCount}
  const notifBtn=el('notifBtn');
  if(notifBtn)notifBtn.setAttribute('aria-label',issueCount?`${issueCount} incidencias de datos. Revisar.`:'Sin incidencias de datos');
  const prevPage = S._lastPage;
  if (prevPage === 'settings' && window.Settings) window.Settings.unmount();
  if (prevPage === 'profile' && window.Profile) window.Profile.unmount();
  el('view').innerHTML = S.page === 'dashboard' ? dashboard()
    : (S.page === 'lockers' || S.page === 'people') ? lockersManagement()
    : S.page === 'history' ? movementsPage()
    : S.page === 'issues' ? issuesPage()
    : S.page === 'settings' ? settingsView()
    : S.page === 'profile' ? profileView()
    : S.page === 'offboarding' ? offboardingView() : issuesPage();
  el('view').setAttribute('aria-busy','false');
  const meta = PAGES[S.page] || PAGES.dashboard;
  const title = el('topbarTitle'); if (title) title.textContent = meta.title;
  document.title = `${meta.title} · Grand Sirenis Locker App`;
  if (S.page === 'settings' && window.Settings) {
    window.Settings.mount(el('view'), (S.user && S.user.name) ? S.user.name : '');
  }
  if (S.page === 'profile' && window.Profile) {
    window.Profile.mount(el('view'));
  }
  S._lastPage = S.page;
  if (S.page === 'dashboard' && !S.movementStats) {
    loadDashboardStats().then(()=>{ if(S.page==='dashboard') render(); }).catch(()=>{});
  }

  /* Indicador de estado del servidor en sidebar (comprobación real, no solo navigator.onLine) */
  updateServerStatusIndicator();
}
function go(page,push=true,opts={}){
  if(!PAGES[page])return;
  S.page=page;S.search='';S.historySearch='';S.filter='';S.block='';S.pageNum=1;S.attention=!!opts.attention;
  if(page==='lockers')S.activeTab='inventario';
  if(page==='people')S.activeTab='colaboradores';
  if(opts.filter)S.filter=opts.filter;
  if(opts.block)S.block=opts.block;
  if(push&&location.hash!==`#${page}`)history.pushState({page},'',`#${page}`);
  // Cargar scripts específicos por página (carga diferida)
  loadPageScripts(page);
  render();
  window.scrollTo({top:0,behavior:'auto'});
  playViewEnter();
  el('view').querySelector('h1')?.focus({preventScroll:true});
  announce(`Vista: ${PAGES[page].title}`);
}
// Menú hamburguesa (tablet y móvil)
function setMobileMenu(open){
  const toggle=el('menuToggle');
  const overlay=el('menuOverlay');
  const sidebar=el('sidebar');
  if(!toggle||!sidebar)return;
  const wasOpen=document.body.classList.contains('menu-open');
  document.body.classList.toggle('menu-open',open);
  toggle.setAttribute('aria-expanded',open?'true':'false');
  toggle.setAttribute('aria-label',open?'Cerrar menú de navegación':'Abrir menú de navegación');
  if(overlay){if(open)overlay.removeAttribute('hidden');else overlay.setAttribute('hidden','')}
  if(open&&!wasOpen){
    const target=sidebar.querySelector('.nav-btn[aria-current="page"],.nav-btn.active,.nav-btn');
    target?.focus({preventScroll:true});
  }else if(!open&&wasOpen){
    toggle.focus({preventScroll:true});
  }
}
function toggleMobileMenu(open){
  setMobileMenu(typeof open==='boolean'?open:!document.body.classList.contains('menu-open'));
}
function initMobileMenu(){
  const toggle=el('menuToggle');
  const sidebar=el('sidebar');
  if(!toggle||!sidebar)return;
  el('menuOverlay')?.removeAttribute('hidden');
  toggle.addEventListener('click',()=>toggleMobileMenu());
  el('sidebarClose')?.addEventListener('click',()=>toggleMobileMenu(false));
  el('menuOverlay')?.addEventListener('click',()=>toggleMobileMenu(false));
  el('nav')?.addEventListener('click',e=>{
    if(e.target.closest('.nav-btn'))toggleMobileMenu(false);
  });
  document.addEventListener('keydown',e=>{
    if(e.key==='Escape'&&document.body.classList.contains('menu-open')){e.preventDefault();toggleMobileMenu(false)}
  });
  window.addEventListener('resize',()=>{
    if(window.innerWidth>980)setMobileMenu(false);
  });
}
// Cargar scripts específicos por página de forma diferida
function loadPageScripts(page){
  const loaded=S.loadedScripts||new Set();
  if(loaded.has(page))return;// ya cargado
  const mappings={
    settings:['assets/js/settings.js'],
    profile:['assets/js/profile.js']
  };
  const scripts=mappings[page]||[];
  scripts.forEach(src=>{
    if(loaded.has(src))return;// ya cargado
    const el=document.createElement('script');
    el.src=src;el.defer=true;el.onload=()=>{loaded.add(src);if(S.page===page)render()};
    el.onerror=()=>{// script no existente, continuar sin error
      document.head.removeChild(el);
    };
    document.head.appendChild(el);
  });
  if(scripts.length)loaded.add(page);
}
function opt(value,label,selected){return `<option value="${esc(value)}" ${String(value)===String(selected)?'selected':''}>${esc(label)}</option>`}
function select(values,selected='',empty='Selecciona una opción'){return `<option value="" ${!selected?'selected':''} disabled>${esc(empty)}</option>`+values.map(x=>Array.isArray(x)?opt(x[0],x[1],selected):opt(x,x,selected)).join('')}
function item(label,name,kind='text',value='',extra='',full=false){const required=extra.includes('required');return `<div class="form-item ${full?'full':''}"><label for="f_${esc(name)}">${esc(label)} ${required?'<span class="required">*</span>':''}</label>${kind==='textarea'?`<textarea id="f_${esc(name)}" name="${esc(name)}" ${extra} placeholder="Observaciones, novedades o aclaraciones…">${esc(value)}</textarea>`:kind==='select'?`<select id="f_${esc(name)}" name="${esc(name)}" ${extra}>${value}</select>`:`<input id="f_${esc(name)}" name="${esc(name)}" type="${kind}" ${extra} value="${esc(value)}">`}</div>`}
const today=()=>item('Fecha','date','date',now(),'required');
const by=()=>item('Responsable del movimiento','by','text',S.user.name,'maxlength="120" required');
const notes=(required=false)=>item('Observaciones / motivo','notes','textarea','','maxlength="1500" '+(required?'required':''),true);
function modal(title,content,formAction='',submitText='Guardar cambios',danger=false){
  S.lastFocus=document.activeElement;
  const buttons=formAction?`<button type="button" class="btn" data-action="close">Cancelar</button><button type="submit" form="operationForm" class="btn ${danger?'btn-danger':'btn-primary'}">${esc(submitText)}</button>`:`<button type="button" class="btn btn-navy" data-action="close">Cerrar</button>`;
  el('modalRoot').innerHTML=`<div class="modal-backdrop" id="overlay"><section class="modal" role="dialog" aria-modal="true" aria-labelledby="modalTitle"><header class="modal-head"><h2 id="modalTitle">${esc(title)}</h2><button type="button" class="modal-close" data-action="close" aria-label="Cerrar">${icon('x')}</button></header>${formAction?`<form id="operationForm" data-resource="${formAction}"><div class="modal-body">${content}</div></form>`:`<div class="modal-body">${content}</div>`}<footer class="modal-foot">${buttons}</footer></section></div>`;
  const focus=el('modalRoot').querySelector('input:not([type=hidden]),select,textarea,button');focus?.focus();
  document.body.classList.add('modal-open');
  announce(title);
}
function close(){
  el('modalRoot').innerHTML='';
  document.body.classList.remove('modal-open');
  if(S.lastFocus&&document.contains(S.lastFocus))S.lastFocus.focus();
  else el('view').querySelector('h1')?.focus({preventScroll:true});
  S.lastFocus=null;
}
function openAssign(id=''){const opts=available();if(!opts.length){notify('No hay lockers disponibles confirmados.',true);return}const lockers=[['auto','Asignación automática (primero disponible)'],...opts.map(l=>[l.id,`Locker ${l.id} · Bloque ${l.block}`])];
  modal('Asignar un locker',`<div class="form-note">El sistema solo permite asignar casilleros confirmados como disponibles. Puedes seleccionar uno o usar asignación automática.</div><div class="form-grid">${item('Locker disponible','locker','select',select(lockers,id||'auto'),'required')}${today()}${item('Nombre y apellidos','name','text','','required maxlength="160"',true)}${item('Departamento','department','text','','required maxlength="120"')}${item('Jefe inmediato','supervisor','text','','maxlength="160"')}${item('Documento de identidad','document','text','','required maxlength="30"',true)}${item('Teléfono','phone','tel','','maxlength="30" required')}${item('Condición física','condition','select',select(['Bueno','Regular','Malo'],'Bueno'),'required')}${by()}${notes()}</div>`, 'assign','Confirmar asignación');
}
function openRelease(id=''){const a=allocated();if(!a.length){notify('No hay casilleros asignados para liberar.',true);return}const id0=id||a[0].id;const statuses=[['Disponible','Disponible · llave entregada'],['Sin llave','Sin llave'],['Dañado','Dañado'],['Bloqueado','Mantener bloqueado']];
  modal('Liberar locker',`<div class="form-note warn">Al confirmar se retira la asignación del colaborador. El casillero queda disponible solo si está en buen estado y tiene llave. No se controla ninguna cerradura física.</div><div class="form-grid">${item('Locker asignado','locker','select',select(a.map(l=>[l.id,`${l.id} · ${l.name}`]),id0),'required')}${today()}${item('Motivo de salida','reason','select',select(['Salida del hotel','Renuncia','Fin de contrato','Cambio de locker','Otro'],'Salida del hotel'),'required')}${item('Estado al devolver','outcome','select',select(statuses,'Disponible'),'required')}${by()}${notes()}</div>`, 'release','Liberar y registrar',true);
}
function openTransfer(id=''){const a=allocated(),free=available();if(!a.length||!free.length){notify('Necesitas al menos un locker asignado y otro disponible.',true);return}modal('Trasladar colaborador',`<div class="form-note">El cambio conserva los datos del colaborador y registra origen, destino y estado final del locker anterior.</div><div class="form-grid">${item('Locker de origen','source','select',select(a.map(l=>[l.id,`${l.id} · ${l.name}`]),id||a[0].id),'required')}${item('Locker de destino','target','select',select(free.map(l=>[l.id,l.id]),free[0].id),'required')}${item('Estado del locker anterior','oldOutcome','select',select(['Disponible','Sin llave','Dañado','Bloqueado'],'Disponible'),'required')}${today()}${by()}${notes()}</div>`, 'transfer','Confirmar traslado')}
function openStatus(id=''){const list=S.lockers.filter(l=>l.status!=='Asignado').sort(compare);if(!list.length){notify('No hay lockers sin asignación.',true);return}modal('Cambiar estado físico',`<div class="form-note warn">Un locker asignado no se puede poner en «Disponible» desde aquí. Primero debes liberarlo. Los datos contradictorios requieren validación.</div><div class="form-grid">${item('Locker','locker','select',select(list.map(l=>[l.id,`${l.id} · ${l.status}`]),id||list[0].id),'required')}${item('Nuevo estado','status','select',select(['Disponible','Sin llave','Dañado','Bloqueado','Ocupado','Revisión'],'Bloqueado'),'required')}${by()}${notes(true)}</div>`, 'status','Actualizar estado')}
function openEdit(id){const l=get(id);if(!l||l.status!=='Asignado')return;modal(`Editar asignación · ${l.id}`,`<div class="form-note">Cada corrección se guarda en la bitácora, con sus datos anteriores y nuevos. Para cambiar de titular, libera y realiza una nueva asignación.</div><input type="hidden" name="locker" value="${esc(l.id)}"><div class="form-grid">${item('Nombre y apellidos','name','text',l.name,'required maxlength="160"',true)}${item('Departamento','department','text',l.department,'required maxlength="120"')}${item('Jefe inmediato','supervisor','text',l.supervisor,'maxlength="160"')}${item('Documento de identidad','document','text',l.document||'','required maxlength="30"')}${item('Teléfono','phone','tel',l.phone||'','maxlength="30" required')}${item('Fecha de entrega verificada','date','date',l.date||now(),'required')}${item('Condición física','condition','select',select(['Bueno','Regular','Malo'],l.condition||'Bueno'),'required')}${by()}${notes(true)}</div>`, 'edit','Guardar corrección')}
function openReconcile(id){const l=get(id);if(!l||l.status==='Asignado')return;const options=['Disponible','Asignado','Sin llave','Dañado','Bloqueado','Ocupado','Revisión'];modal(`Verificar · ${id}`,`<div class="form-note warn">Estado de origen: ${esc(l.originalStatus||'no disponible')} · Titular registrado: ${esc(l.name||'sin nombre')}. Antes de marcar disponible, verifica físicamente la llave y la entrega.</div><input type="hidden" name="locker" value="${esc(l.id)}"><div class="form-grid">${item('Estado confirmado','status','select',select(options,l.status),'required')}${by()}${notes(true)}</div>`, 'reconcile','Confirmar validación')}
function movementIcon(type){
  const map={'Asignación':'user-plus','Liberación':'key-round','Traslado':'arrow-right-left','Estado físico':'wrench','Corrección':'pencil','Validación':'shield-check'};
  return map[type]||'history';
}
async function loadLockerTimeline(id,append=false){
  const host=el('lockerTimeline'); if(!host) return;
  const offset=append?(Number(host.dataset.offset)||0):0;
  const more=host.querySelector('[data-action="lockerTimelineMore"]');
  if(more){more.disabled=true;more.textContent='Cargando…';}
  try{
    const d=await request('locker-movements',null,{locker_id:id,limit:10,offset});
    if(id!==host.dataset.locker) return;
    const items=Array.isArray(d.movements)?d.movements:[];
    const list=host.querySelector('.locker-timeline-list');
    const html=items.map(m=>`<article class="locker-tl-item"><span class="locker-tl-icon" aria-hidden="true">${icon(movementIcon(m.type))}</span><div class="locker-tl-body"><div class="locker-tl-top"><strong>${esc(m.type||'Movimiento')}</strong><time datetime="${esc(m.at||'')}">${fmtDate(m.at)} · ${esc(fmtClock(m.at)||'')}</time></div><p class="locker-tl-desc">${esc(m.description||'—')}</p><div class="locker-tl-meta"><span>Locker: <b>${esc(m.locker||id)}</b></span>${m.from||m.to?`<span>Estado: ${esc(m.from||'—')} → ${esc(m.to||'—')}</span>`:''}${m.by?`<span>Responsable: ${esc(m.by)}</span>`:''}</div></div></article>`).join('');
    if(append&&list) list.insertAdjacentHTML('beforeend',html);
    else if(list) list.innerHTML=html||`<div class="empty"><span class="empty-icon">${icon('history')}</span>No hay movimientos registrados para este locker.</div>`;
    host.dataset.offset=String(offset+items.length);
    host.dataset.hasMore=d.hasMore?'1':'0';
    const wrap=host.querySelector('.locker-tl-more');
    if(wrap) wrap.innerHTML=d.hasMore?button('lockerTimelineMore','Cargar más','btn btn-sm',id,'chevron-down'):'';
  }catch(e){
    if(!append&&host.querySelector('.locker-timeline-list')) host.querySelector('.locker-timeline-list').innerHTML=`<div class="empty"><span class="empty-icon">${icon('triangle-alert')}</span>${esc(e.message||'No se pudo cargar el historial.')}</div>`;
    else notify(e.message||'No se pudo cargar el historial.',true);
  }
}
function openLockerDetailTab(id,tab){
  const root=el('modalRoot');
  if(!root) return;
  root.querySelectorAll('[data-action="lockerDetailTab"]').forEach(b=>{const on=b.dataset.tab===tab;b.classList.toggle('is-active',on);b.setAttribute('aria-selected',on?'true':'false');});
  root.querySelectorAll('.detail-panel').forEach(p=>p.classList.toggle('hidden',p.dataset.panel!==tab));
}
function openDetail(id,tab='detalle'){
  const l=get(id);if(!l)return;
  const labels=[['Código',l.id],['Bloque',l.block],['Estado operativo',l.status],['Colaborador',l.name||'Sin asignar'],['Departamento',l.department||'—'],['Jefe inmediato',l.supervisor||'—'],['Condición',l.condition||'—'],['Fecha de entrega',l.date?fmtDate(l.date):(l.dateRaw||'—')],['Entregado por',l.deliveredBy||'—'],['Antiguo titular',l.previousOwner||'—'],['Estado original',l.originalStatus||'—'],['Observaciones',l.reason||'—']];
  const actions=[];
  if(l.status==='Disponible'&&!l.name)actions.push(button('assign','Asignar','btn btn-primary',id,'plus'));
  if(l.status==='Asignado'){actions.push(button('edit','Editar','btn',id,'pencil'),button('release','Liberar','btn btn-primary',id,'key-round'),button('transfer','Trasladar','btn',id,'arrow-right-left'));if(S.user.isAdmin)actions.push(button('reprintCertificate','Reimprimir acta','btn',id,'printer'))}
  else{actions.push(button('reconcile','Verificar','btn',id,'shield-check'),button('status','Estado físico','btn btn-primary',id,'wrench'))}
  const detail=`<div class="detail-grid">${labels.map(([a,b])=>`<div class="detail"><div class="detail-label">${esc(a)}</div><div class="detail-value">${esc(b)}</div></div>`).join('')}</div><div class="form-note detail-note">La información original se mantiene en la base de datos. Las nuevas operaciones quedan registradas.</div><div class="detail-actions">${actions.join('')}</div>`;
  const timeline=`<div class="locker-timeline" id="lockerTimeline" data-locker="${esc(id)}" data-offset="0" data-has-more="0"><div class="locker-timeline-list"><div class="empty"><span class="empty-icon">${icon('history')}</span>Cargando historial…</div></div><div class="locker-tl-more"></div></div>`;
  modal(`Locker ${id}`,`<div class="detail-tabs" role="tablist" aria-label="Detalle de locker"><button type="button" class="detail-tab${tab==='detalle'?' is-active':''}" data-action="lockerDetailTab" data-id="${esc(id)}" data-tab="detalle" role="tab" aria-selected="${tab==='detalle'}">Detalle</button><button type="button" class="detail-tab${tab==='historial'?' is-active':''}" data-action="lockerDetailTab" data-id="${esc(id)}" data-tab="historial" role="tab" aria-selected="${tab==='historial'}">Historial del locker</button></div><section class="detail-panel${tab==='detalle'?'':' hidden'}" data-panel="detalle">${detail}</section><section class="detail-panel${tab==='historial'?'':' hidden'}" data-panel="historial">${timeline}</section>`);
  loadLockerTimeline(id,false);
}
function exportData(type){window.location.href=`api.php?resource=export&type=${encodeURIComponent(type)}`}
async function reprintCertificate(id){
  const l=get(id);
  if(!l||l.status!=='Asignado'){notify('El certificado solo está disponible para lockers asignados.',true);return}
  try{
    const result=await request('assignment-certificate',{locker_id:id});
    if(result.ok&&result.certData){S.certificate=result.certData;openCertificate();return}
    notify(result.message||'No se pudo recuperar el acta de asignación.',true);
  }catch(e){notify(e.message||'No se pudo recuperar el acta de asignación.',true)}
}
async function submit(form){
  if(!form.reportValidity())return;
  const resource=form.dataset.resource;
  const payload=Object.fromEntries(new FormData(form).entries());
  const submitButton=el('modalRoot').querySelector('button[type=submit]');
  if(submitButton){submitButton.disabled=true;submitButton.textContent='Guardando…'}
  form.setAttribute('aria-busy','true');
  try{
    const result=await request(resource,payload);
    // La tabla debe repintarse: load(false) actualiza datos pero no renderiza.
    // force=true evita que una carga en vuelo anterior deje el locker con estado viejo.
    await load(false,true);render();
    broadcast({type:'data'});
    if(!result.ok){close();notify(result.message);return}
    if(result.certData)showCertificate(result.certData,result.message);
    else{close();notify(result.message)}
  }
  catch(e){
    // Si hubo conflicto (409), el estado local puede estar desactualizado: refrescar
    // para que el usuario vea el estado real y no repita la misma operación.
    notify(e.message,true);
    try{await load(false,true);render()}catch(_){}
    if(submitButton){submitButton.disabled=false;submitButton.textContent='Volver a intentar'}
  }
  finally{form.removeAttribute('aria-busy')}
}
function showCertificate(certData,message){
  const html = `<div class="certificate-result"><h2>¡Acta de asignación generada!</h2><p>${esc(message)}</p><div class="certificate-details"><p>Locker: ${esc(certData.locker_number)} · Bloque ${esc(certData.block_number)}</p><p>Colaborador: ${esc(certData.student_name)}</p><p>Departamento: ${esc(certData.department)}</p><p>Año: ${esc(certData.assignment_year)}</p></div><button type="button" class="btn btn-gold" data-action="print-certificate">${icon('printer')} Ver e imprimir acta</button></div>`;
  el('modalRoot').innerHTML=`<div class="modal-backdrop" id="overlay"><section class="modal" role="dialog" aria-modal="true" aria-labelledby="modalTitle"><header class="modal-head"><h2 id="modalTitle">Certificado de asignación</h2><button type="button" class="modal-close" data-action="close" aria-label="Cerrar">${icon('x')}</button></header><div class="modal-body">${html}</div><footer class="modal-foot"><button type="button" class="btn btn-navy" data-action="close">Cerrar</button></footer></section></div>`;
  document.body.classList.add('modal-open');
  announce('Certificado de asignación generado');
  // Add event listener for print button
  const printBtn = el('modalRoot').querySelector('[data-action="print-certificate"]');
  S.certificate=certData;
  if(printBtn){printBtn.addEventListener('click',()=>openCertificate());}
}
/** Abre el acta oficial (assets/certificate.html) con los datos de la asignación. */
function openCertificate(){
  const data=S.certificate;
  if(!data||typeof data!=='object'){notify('No hay datos de asignación para generar el acta.',true);return}
  try{sessionStorage.setItem('lockerCertificateData',JSON.stringify(data))}
  catch(e){notify('No se pudo preparar el acta.',true);return}
  close();
  const certWindow=window.open('assets/certificate.html','_blank');
  if(!certWindow){sessionStorage.removeItem('lockerCertificateData');notify('Permite las ventanas emergentes para ver el acta.',true)}
}
async function refreshDashboard(){
  const btn=document.querySelector('[data-action="refresh"]');
  if(btn){btn.disabled=true;btn.setAttribute('aria-busy','true')}
  try{await load(false);S.movementStats=null;await loadDashboardStats(true);render();notify('Datos actualizados desde MySQL.')}
  catch(e){notify(e.message,true)}
  finally{const next=document.querySelector('[data-action="refresh"]');if(next){next.disabled=false;next.removeAttribute('aria-busy')}}
}
function handle(action,id=''){
  if(action==='close'){close();return}if(action==='assign'){openAssign(id);return}if(action==='release'){openRelease(id);return}if(action==='transfer'){openTransfer(id);return}if(action==='status'){openStatus(id);return}if(action==='edit'){openEdit(id);return}if(action==='reconcile'){openReconcile(id);return}if(action==='detail'){openDetail(id);return}if(action==='reprintCertificate'){reprintCertificate(id);return}if(action==='lockerDetailTab'){openLockerDetailTab(id,window.__lockerTab||'detalle');return}if(action==='lockerTimelineMore'){loadLockerTimeline(id,true);return}if(action==='offboarding-search'){offboardingSearch();return}if(action==='offboarding-select'){offboardingSelect(id);return}if(action==='offboarding-confirm'){offboardingConfirm();return}if(action==='offboarding-print'){window.print();return}if(action==='offboarding-cancel'){offboardingCancel();return}if(action==='historyMore'){loadHistoryPage((S.historyPage||1)+1).catch(()=>notify('No se pudieron cargar más movimientos.',true));return}
  if(action==='block'){go('lockers',true,{block:id});return}
  if(action==='filterStatus'){go('lockers',true,{filter:id});return}
  if(action==='viewAvailable'){go('lockers',true,{filter:'Disponible'});return}
  if(action==='toggleAttention'){S.attention=id==='off'?false:!S.attention;S.page='lockers';S.activeTab='inventario';S.filter='';S.pageNum=1;if(location.hash!=='#lockers')history.pushState({},'', '#lockers');render();announce(S.attention?`Requieren atención: ${attentionLockers().length}`:'Inventario completo');return}
  if(action==='activityRange'){const n=Number(id);if(RANGES.includes(n)&&n!==S.activityRange){S.activityRange=n;render();loadDashboardStats().then(()=>{if(S.page==='dashboard'&&S.activityRange===n)render()}).catch(()=>{});document.querySelector(`[data-action="activityRange"][data-id="${n}"]`)?.focus({preventScroll:true})}return}
  if(action==='refresh'){refreshDashboard();return}
  if(action==='gestionTab'){S.activeTab=id;S.page=id==='inventario'?'lockers':'people';if(id!=='inventario')S.attention=false;if(location.hash!==`#${S.page}`)history.pushState({},'',`#${S.page}`);render();el('view').querySelector('h1')?.focus({preventScroll:true});announce(`Vista: ${id==='inventario'?'Inventario':'Colaboradores'}`);return}
  if(action==='viewLockers'){go('lockers');return}if(action==='viewHistory'){go('history');return}if(action==='viewIssues'){go('issues');return}
  if(action==='exportInventory'){exportData('inventory');return}if(action==='exportHistory'){exportData('history');return}if(action==='exportBackup'){exportData('backup');return}
  if(action==='prev'){S.pageNum=Math.max(1,S.pageNum-1);render();return}if(action==='next'){S.pageNum++;render();return}
  if(action==='clearSearch'){S.search='';S.historySearch='';S.pageNum=1;render();(el('searchInput')||el('historySearch'))?.focus();return}
  if(action==='install'&&S.installPrompt){const event=S.installPrompt;S.installPrompt=null;event.prompt();return}
  if(action==='logout'){document.querySelector('form[action="logout.php"]')?.submit();return}
}

// Funciones del módulo de salida de personal

function offboardingSearch(){
  const query = el('offboardingQuery')?.value.trim() || '';
  if(!query){ notify('Ingresa un nombre para buscar.',true); return; }
  request('offboarding', null, {action:'search',q:query}).then(result => {
    if(!result.ok){ notify(result.message||'Error en la búsqueda.',true); return; }
    const results = result.results || [];
    S.offboarding = {results, person:null, lockers:[], selected:[]};
    const list = el('offboardingResults');
    if(!list)return;
    list.innerHTML = results.length ? results.map((r,i)=>{
      const meta = [r.department, r.document_hint].filter(Boolean).join(' · ');
      return `<button type="button" class="result-item" data-action="offboarding-select" data-id="${i}"><strong>${esc(r.display_name)}</strong>${meta?`<small>${esc(meta)}</small>`:''}<small>${esc(String(r.locker_count))} lockers</small></button>`;
    }).join('') : '<div class="no-results">No se encontraron colaboradores.</div>';
    list.classList.remove('hidden');
    el('offboardingPreview')?.classList.add('hidden');
    el('offboardingProcess')?.classList.add('hidden');
    el('offboardingResult')?.classList.add('hidden');
    list.querySelector('[data-action="offboarding-select"]')?.classList.add('highlight');
  }).catch(e=>{ notify(e.message||'Error inesperado.',true); });
}

function offboardingSelect(index){
  const st = S.offboarding || {};
  const r = (st.results || [])[Number(index)];
  if(!r)return;
  const params = {action:'getLockers', person:r.display_name, department:r.department||'', document:r.document||''};
  request('offboarding', null, params).then(result => {
    if(!result.ok){ notify(result.message||'No se pudieron cargar los lockers.',true); return; }
    const lockers = result.lockers || [];
    S.offboarding = Object.assign({}, st, {person:r, lockers, selected:lockers.map(l=>String(l.id))});
    const preview = el('offboardingPreview');
    if(!preview)return;
    el('offboardingPersonName').textContent = r.display_name;
    el('offboardingPersonMeta').textContent = [r.department, r.document_hint].filter(Boolean).join(' · ');
    el('offboardingLockerCount').textContent = String(lockers.length);
    el('offboardingLockerList').innerHTML = lockers.length ? lockers.map(l=>`<label class="offboarding-locker"><input type="checkbox" class="offboarding-locker-check" data-locker="${esc(l.id)}" checked><span><strong>${esc(l.id)}</strong> · ${esc(l.status)}</span><small>${esc(l.block_no ? 'Bloque '+l.block_no : '')} ${esc(l.assigned_date||'')}</small></label>`).join('') : '<div class="no-results">Este colaborador no tiene lockers asignados.</div>';
    el('offboardingPersonName2').textContent = r.display_name;
    el('offboardingLockerIds').value = S.offboarding.selected.join(',');
    el('offboardingLockerCount2').textContent = String(S.offboarding.selected.length);
    const confirmBtn = document.querySelector('[data-action="offboarding-confirm"]');
    if(confirmBtn)confirmBtn.disabled = S.offboarding.selected.length === 0;
    preview.classList.remove('hidden');
    el('offboardingProcess')?.classList.remove('hidden');
    el('offboardingResult')?.classList.add('hidden');
    preview.scrollIntoView({behavior:'smooth',block:'nearest'});
  }).catch(e=>{ notify(e.message||'Error inesperado.',true); });
}

function offboardingToggle(input){
  const st = S.offboarding;
  if(!st || !input)return;
  const id = input.dataset.locker || '';
  st.selected = input.checked ? st.selected.filter(x=>x!==id).concat(id) : st.selected.filter(x=>x!==id);
  el('offboardingLockerIds').value = st.selected.join(',');
  el('offboardingLockerCount2').textContent = String(st.selected.length);
  const confirmBtn = document.querySelector('[data-action="offboarding-confirm"]');
  if(confirmBtn)confirmBtn.disabled = st.selected.length === 0;
}

function offboardingConfirm(){
  const st = S.offboarding || {};
  const person = st.person || null;
  if(!person){ notify('No hay colaborador seleccionado.',true); return; }
  const ids = st.selected || [];
  if(!ids.length){ notify('Selecciona al menos un locker.',true); return; }
  const reason = el('offboardingReason')?.value || '';
  const notes = el('offboardingNotes')?.value || '';
  if(!reason){ notify('Indica el motivo de salida.',true); el('offboardingReason')?.focus(); return; }
  if(!confirm(`¿Seguro deseas liberar ${ids.length} locker(s) de ${person.display_name}? Esta acción no se puede deshacer.`)){ return; }
  const body = {action:'process', lockerIds:ids, person:person.display_name, department:person.department||'', document:person.document||'', reason, notes, outcome:'Disponible', date:now()};
  const confirmBtn = document.querySelector('[data-action="offboarding-confirm"]');
  if(confirmBtn)confirmBtn.disabled = true;
  request('offboarding', body).then(result => {
    if(!result.ok){ notify(result.message||'Error en la confirmación.',true); return; }
    offboardingReport(result, person, reason);
    // No conservar el documento/teléfono del titular en memoria tras la liberación.
    S.offboarding = {results:[], person:null, lockers:[], selected:[]};
  }).catch(e=>{ notify(e.message||'Error inesperado.',true); })
    .finally(()=>{ if(confirmBtn)confirmBtn.disabled = false; });
}

function offboardingReport(result, person, reason){
  const r = result.report || {};
  const items = arr => (arr && arr.length) ? `<ul>${arr.map(x=>`<li>${esc(x)}</li>`).join('')}</ul>` : '<p class="offboarding-empty">Ninguno.</p>';
  const node = el('offboardingResult');
  if(!node)return;
  node.innerHTML = `<div class="offboarding-report">
    <h2>Informe de salida de personal</h2>
    <div class="offboarding-report-grid">
      <div><span>Colaborador</span><strong>${esc(r.person || (person && person.display_name) || '')}</strong></div>
      <div><span>Departamento</span><strong>${esc(r.department || '')}</strong></div>
      <div><span>Fecha</span><strong>${esc(r.date || '')}</strong></div>
      <div><span>Responsable</span><strong>${esc(r.by || '')}</strong></div>
      <div><span>Motivo</span><strong>${esc(reason || '')}</strong></div>
      <div><span>Lockers encontrados</span><strong>${esc(String(r.found ?? 0))}</strong></div>
      <div><span>Lockers liberados</span><strong>${esc(String(r.released ?? 0))}</strong></div>
      <div><span>Lockers no procesados</span><strong>${esc(String(r.notProcessed ?? 0))}</strong></div>
    </div>
    <h3>Lockers liberados</h3>${items(r.releasedLockers)}
    <h3>Lockers no procesados y motivos</h3>${items(r.notProcessedDetails && r.notProcessedDetails.length ? r.notProcessedDetails : r.errorMessages)}
    <div class="offboarding-actions"><button type="button" class="btn btn-primary offboarding-print" data-action="offboarding-print">${icon('printer')} Imprimir informe</button></div>
  </div>`;
  node.classList.remove('hidden');
  node.scrollIntoView({behavior:'smooth',block:'nearest'});
  announce('Informe de salida generado');
}

function offboardingCancel(){
  S.offboarding = null; close(); render(); notify('Operación cancelada.');
}

/** Cambiar contraseña desde el perfil.
 *  - Verifica la contraseña actual.
 *  - Confirma la nueva contraseña.
 *  - Haz hash con password_hash.
 *  - Revoca sesiones anteriores.
 */
function changePassword(){
  const current = el('password_current')?.value || '';
  const newPass = el('password_new')?.value || '';
  const confirm = el('password_confirm')?.value || '';
  if(!current || !newPass || !confirm) { notify('Completa todos los campos.',true); return; }
  if(newPass !== confirm) { notify('Las contraseñas nuevas no coinciden.',true); return; }
  // Enviar a API: acción change-password con current/新password
  fetch('api.php?resource=profile&action=change-password', {
    method: 'POST',
    credentials: 'same-origin',
    headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': csrf },
    body: JSON.stringify({ current_password: current, new_password: newPass, confirm_password: confirm })
  })
  .then(r => r.ok ? r.json() : { ok: false, message: 'Error de red' })
  .then(data => {
    if(data.ok){
      notify(data.message||'Contraseña actualizada.',false);
      // Recargar página para reflejar el nuevo estado
      setTimeout(()=>{ window.location.reload(); }, 1500);
    }else{
      notify(data.message||'Error al cambiar contraseña.',true);
    }
  })
  .catch(e => { notify(e.message||'Error inesperado.',true); });
}

document.addEventListener('click',e=>{const nav=e.target.closest('[data-page]');if(nav){go(nav.dataset.page);return}const b=e.target.closest('[data-action]');if(b){if(b.dataset.action==='lockerDetailTab')window.__lockerTab=b.dataset.tab||'detalle';handle(b.dataset.action,b.dataset.id||'');return}if(e.target.id==='overlay')close()});
document.addEventListener('change',e=>{if(e.target?.classList?.contains('offboarding-locker-check'))offboardingToggle(e.target)});
document.addEventListener('input',e=>{
  const t=e.target;
  if(t.id!=='searchInput'&&t.id!=='historySearch')return;
  const key=t.id==='historySearch'?'historySearch':'search';
  const caret=t.selectionStart;
  S[key]=t.value;S.pageNum=1;
  clearTimeout(S.searchTimer);
  S.searchTimer=setTimeout(()=>{
    render();
    const next=el(t.id);
    if(next){next.focus();if(caret!==null)next.setSelectionRange(caret,caret)}
  },110);
});
document.addEventListener('change',e=>{if(e.target.id==='blockFilter'){S.block=e.target.value;S.pageNum=1;render()}if(e.target.id==='statusFilter'){S.filter=e.target.value;S.pageNum=1;render()}});
document.addEventListener('submit',e=>{if(e.target.id==='operationForm'){e.preventDefault();submit(e.target)}});
/* Tooltip de los gráficos: solo presentación; los datos están en el aria-label. */
document.addEventListener('pointermove',e=>{
  const hit=e.target.closest?.('[data-chart-day]');
  if(!hit)return;
  const stage=hit.closest('.chart-stage');
  const tip=stage?.querySelector('.chart-tip');
  if(!tip)return;
  const r=stage.getBoundingClientRect();
  const n=Number(hit.dataset.value||0);
  tip.innerHTML=`<b>${esc(hit.dataset.label)}</b> · ${n} ${n===1?'movimiento':'movimientos'}`;
  tip.style.setProperty('--tip-x',`${(e.clientX-r.left).toFixed(1)}px`);
  tip.style.setProperty('--tip-y',`${(e.clientY-r.top).toFixed(1)}px`);
  tip.classList.add('is-on');
});
document.addEventListener('pointerout',e=>{
  const hit=e.target.closest?.('[data-chart-day]');
  if(!hit)return;
  if(hit.contains(e.relatedTarget))return;
  hit.closest('.chart-stage')?.querySelector('.chart-tip')?.classList.remove('is-on');
});
window.addEventListener('scroll',()=>{document.querySelectorAll('.chart-tip.is-on').forEach(t=>t.classList.remove('is-on'))},{passive:true});
document.addEventListener('keydown',e=>{
  const root=el('modalRoot');
  const open=!!root.innerHTML;
  if(e.key==='Escape'&&open){close();return}
  if(e.key!=='Tab'||!open)return;
  const focusable=[...root.querySelectorAll('a[href],button:not([disabled]),input:not([disabled]),select:not([disabled]),textarea:not([disabled]),[tabindex]:not([tabindex="-1"])')].filter(n=>n.offsetParent!==null);
  if(!focusable.length)return;
  const first=focusable[0],last=focusable[focusable.length-1];
  if(e.shiftKey&&document.activeElement===first){e.preventDefault();last.focus()}
  else if(!e.shiftKey&&document.activeElement===last){e.preventDefault();first.focus()}
});
function syncFromUrl(){
  const key=(location.hash||'').slice(1);
  if(!key){if(S.page!=='dashboard')go('dashboard',false);return}
  if(!PAGES[key]||key===S.page)return; // anclas internas como #view no cambian de vista
  go(key,false);
}
window.addEventListener('popstate',syncFromUrl);
window.addEventListener('hashchange',syncFromUrl);
window.addEventListener('offline',()=>{connection(true);S.serverStatus='no-server';updateServerStatusIndicator();});
window.addEventListener('online',()=>{connection(false);checkServerStatus();});
window.addEventListener('beforeinstallprompt',e=>{e.preventDefault();S.installPrompt=e});
if('serviceWorker' in navigator){window.addEventListener('load',()=>navigator.serviceWorker.register('sw.js').catch(()=>{}))}

function updateServerStatusIndicator(emit=true){
  const dot = el('serverStatusDot');
  const text = el('serverStatusText');
  if (!dot || !text) return;
  dot.className = 'status-dot ' + (S.serverStatus === 'connected' ? 'online' : S.serverStatus === 'no-mysql' ? 'warning' : 'offline');
  text.textContent = S.serverStatus === 'connected' ? 'Conectado al servidor'
    : S.serverStatus === 'no-mysql' ? 'PHP disponible, MySQL no responde'
    : 'Sin acceso al servidor';
  if(emit)broadcast({type:'serverStatus',status:S.serverStatus});
}

async function statusFetch(resource){
  const controller=new AbortController();
  const timeout=setTimeout(()=>controller.abort(),STATUS_TIMEOUT);
  try{
    return await fetch(`api.php?resource=${encodeURIComponent(resource)}`,{credentials:'same-origin',cache:'no-store',headers:{Accept:'application/json','X-CSRF-Token':csrf},signal:controller.signal});
  }catch(_){return null}finally{clearTimeout(timeout)}
}

async function checkServerStatus(){
  const ping=await statusFetch('ping');
  if(!ping||!ping.ok){S.serverStatus='no-server';updateServerStatusIndicator();return}
  const health=await statusFetch('health');
  if(!health){S.serverStatus='no-server';updateServerStatusIndicator();return}
  let data=null;try{data=await health.json()}catch(_){}
  //ok=false con php=true y database=false significa MySQL caído, no PHP.
  if(data&&data.php===true&&data.database===false){S.serverStatus='no-mysql';updateServerStatusIndicator();return}
  if(health.ok&&data&&data.php===true&&data.database===true){S.serverStatus='connected';updateServerStatusIndicator();return}
  S.serverStatus='no-server';updateServerStatusIndicator();
}

let statusTimer=null;
function startStatusPolling(){if(statusTimer)return;statusTimer=setInterval(()=>{if(!document.hidden)checkServerStatus()},30000)}
function stopStatusPolling(){if(statusTimer){clearInterval(statusTimer);statusTimer=null}}
document.addEventListener('visibilitychange',()=>{
  if(document.hidden){stopStatusPolling();return}
  startStatusPolling();checkServerStatus();
  if(S.loaded&&Date.now()-S.loadedAt>60000)load(false).then(()=>render()).catch(()=>{})
});

if(channel){
  channel.addEventListener('message',e=>{
    const msg=e.data||{};
    if(msg.type==='user'){applyUser({name:msg.name,username:msg.username},false);return}
    if(msg.type==='serverStatus'){S.serverStatus=msg.status;updateServerStatusIndicator(false);return}
    if(document.hidden)return; // no recargar datos en pestañas ocultas
    if(msg.type==='data'){load(false).then(()=>render()).catch(()=>{})}
  });
}
startStatusPolling();
checkServerStatus();

// Inicializar menú hamburguesa móvil
initMobileMenu();

load().catch(e=>{el('view').setAttribute('aria-busy','false');el('view').innerHTML=`<div class="error-splash"><h2>No se pudieron cargar los lockers</h2><p>${esc(e.message)}</p><button class="btn btn-primary" id="retry">${icon('refresh-cw')} Reintentar conexión</button><p><small>Comprueba Apache/PHP y MySQL. No se han modificado registros.</small></p></div>`;el('retry')?.addEventListener('click',()=>window.location.reload())});
})();
