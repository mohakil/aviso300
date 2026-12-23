// Motor de avisos de Aviso 300. Es el mismo de la web, sin pantalla.
// La app le pasa cada posicion del GPS y el motor decide cuando hablar.
'use strict';
const cfg={dist:300,pre:false,mob:true};
let own=[],note='';
const navigator_={vibrate(){}};
const say=(t,u)=>hostSay(t,!!u);
const beep=(n=2,f=880)=>hostBeep(n,f);
const onRoute=()=>{},camera=()=>{};
/* ---------- Geometría ---------- */
const R=6371008.8,rad=Math.PI/180;
const dist=(a,b)=>{const x=(b[1]-a[1])*rad*Math.cos((a[0]+b[0])/2*rad),y=(b[0]-a[0])*rad;return Math.hypot(x,y)*R};
const brg=(a,b)=>{const x=(b[1]-a[1])*Math.cos((a[0]+b[0])/2*rad),y=b[0]-a[0];return(Math.atan2(x,y)/rad+360)%360};
const adiff=(a,b)=>Math.abs(((a-b)%360+540)%360-180);
const move=(p,b,m)=>[p[0]+m*Math.cos(b*rad)/R/rad,p[1]+m*Math.sin(b*rad)/R/rad/Math.cos(p[0]*rad)];
const decode=s=>{const out=[];let i=0,la=0,lo=0;const n=()=>{let r=0,sh=0,b;do{b=s.charCodeAt(i++)-63;r|=(b&31)<<sh;sh+=5}while(b>=32);return r&1?~(r>>1):r>>1};while(i<s.length){la+=n();lo+=n();out.push([la/1e5,lo/1e5])}return out};
const mkLine=pts=>{const cum=[0];for(let i=1;i<pts.length;i++)cum.push(cum[i-1]+dist(pts[i-1],pts[i]));return{pts,cum,len:cum[cum.length-1]}};
/* Punto más cercano de una línea; con rumbo, solo tramos en ese sentido. */
function project(line,p,head=null,tol=45,from=0,to=Infinity){
  const k=Math.cos(p[0]*rad);let best=null;
  for(let i=Math.max(1,from);i<line.pts.length&&i<=to;i++){
    const a=line.pts[i-1],b=line.pts[i];
    if(head!==null&&adiff(brg(a,b),head)>tol)continue;
    const ax=(a[1]-p[1])*k,ay=a[0]-p[0],dx=(b[1]-a[1])*k,dy=b[0]-a[0],l=dx*dx+dy*dy;
    const t=l?Math.max(0,Math.min(1,-(ax*dx+ay*dy)/l)):0;
    const off=Math.hypot(ax+t*dx,ay+t*dy)*rad*R;
    if(!best||off<best.off)best={off,i,along:line.cum[i-1]+t*(line.cum[i]-line.cum[i-1])};
  }
  return best;
}
const at=(line,m)=>{m=Math.max(0,Math.min(line.len,m));let i=1;while(i<line.pts.length-1&&line.cum[i]<m)i++;const a=line.pts[i-1],b=line.pts[i],s=line.cum[i]-line.cum[i-1]||1,t=(m-line.cum[i-1])/s;return{p:[a[0]+t*(b[0]-a[0]),a[1]+t*(b[1]-a[1])],b:brg(a,b)}};

let items=[],stretches=[],grid=new Map(),dataAt=0;
const cell=(la,lo)=>Math.floor(la*20)+','+Math.floor(lo*20);
const LABEL={fixed:'Radar fijo',section:'Radar de tramo',trailer:'Radar en remolque',mobile_announced:'Zona de radar móvil',mobile_recurring:'Zona de radar móvil',mobile_stretch:'Zona de radar móvil',reported:'Posible radar',ownfix:'Radar marcado por ti',ownmob:'Radar móvil marcado por ti',gate:'Radar de tramo',mgate:'Zona de radar móvil'};
const MOBILE=new Set(['mobile_announced','mobile_recurring','mobile_stretch','mgate']);

function build(feed,roads){
  const rf=roads?.features||{},today=new Date().toLocaleDateString('sv');
  const its=[],sts=[],folded=new Set();
  const lines=a=>(a||[]).map(x=>mkLine(decode(x.polyline))).filter(l=>l.pts.length>1);
  for(const f of feed.features){
    const p=f.properties;if(p.kind!=='stretch'||p.active===false||f.geometry.type!=='LineString')continue;
    const rd=rf[f.id],mob=p.source==='dgt_invive',g=f.geometry.coordinates.map(c=>[c[1],c[0]]);
    const line=mkLine(rd?.line?decode(rd.line):g);
    const s={id:f.id,mob,name:p.name||'',max:p.maxspeed,line,road:!!rd?.line,box:[90,180,-90,-180]};
    for(const q of line.pts){s.box[0]=Math.min(s.box[0],q[0]-.002);s.box[1]=Math.min(s.box[1],q[1]-.002);s.box[2]=Math.max(s.box[2],q[0]+.002);s.box[3]=Math.max(s.box[3],q[1]+.002)}
    sts.push(s);
    for(const e of['start','end']){
      const ls=lines(rd?.gates?.[e]),pt=e==='start'?g[0]:g[g.length-1];
      if(ls.length&&!mob)folded.add(f.id+(e==='start'?'-from':'-to'));
      if(ls.length||mob)its.push({id:f.id+'#'+e,kind:mob?'mgate':'gate',p:pt,max:p.maxspeed,name:p.name||'',lines:ls,st:s,back:e==='end',group:f.id,hide:true});
    }
  }
  for(const f of feed.features){
    const p=f.properties;if(f.geometry.type!=='Point'||p.active===false||folded.has(f.id))continue;
    if(p.valid_from&&p.valid_from>today||p.valid_to&&p.valid_to<today)continue;
    const c=f.geometry.coordinates;
    its.push({id:f.id,kind:LABEL[p.kind]?p.kind:'fixed',p:[c[1],c[0]],max:p.maxspeed,name:p.name||'',lines:lines(rf[f.id]?.approaches),bearing:p.bearing??null,sure:p.direction_confidence==='high',
      zone:/^mobile/.test(p.kind)?p.radius_m||150:0,group:/^mobile/.test(p.kind)?p.source+p.name:f.id});
  }
  items=its;stretches=sts;index();
}
function index(){
  grid=new Map();
  const all=items.concat(own.map(o=>({id:o.id,kind:o.until?'ownmob':'ownfix',p:o.p,max:null,name:'',lines:[],bearing:o.b,sure:true,zone:0,group:o.id,until:o.until})));
  for(const it of all){const k=cell(...it.p);(grid.get(k)||grid.set(k,[]).get(k)).push(it)}
  index.all=all;
}
const near=p=>{const out=[],a=Math.floor(p[0]*20),b=Math.floor(p[1]*20);for(let i=-1;i<2;i++)for(let j=-1;j<2;j++)out.push(...(grid.get((a+i)+','+(b+j))||[]));return out};

/* ---------- Motor de avisos ----------
   Cada posición del GPS da la distancia a los radares cercanos por la carretera.
   Entre posición y posición (5 veces por segundo) se descuenta lo que el coche
   ha avanzado, así el aviso no espera al siguiente dato del GPS. */
const VOICE_LEAD=.6;           // s: lo que tarda en empezar a sonar
let fix=null,cand=[],state=new Map(),running=false,sect=null,insideMob=null,log=[];
const st=id=>state.get(id)||state.set(id,{}).get(id);

function measure(it,f){
  const d=dist(f.p,it.p),v=f.v;
  if(d>2500)return null;
  if(it.zone){                                   // zona: hasta su borde
    const e=Math.max(0,d-it.zone);
    if(e>0&&(f.h===null||adiff(brg(f.p,it.p),f.h)>40))return null;
    return{it,d:e,road:false};
  }
  if(f.h===null)return null;
  const tol=25+Math.min(f.acc||0,20);let hit=null,opp=false;
  for(const l of it.lines){
    const q=project(l,f.p,f.h);
    if(q&&q.off<=tol){const left=l.len-q.along;if(!hit||left<hit.d)hit={it,d:left,road:true}}
    else{const o=project(l,f.p);if(o&&o.off<=tol&&adiff(at(l,o.along).b,f.h)>120)opp=true}
  }
  if(hit)return hit.d<3?{...hit,gone:true}:hit;
  // Sin carretera conocida: delante y casi en línea recta
  const turn=adiff(brg(f.p,it.p),f.h);
  if(turn>30||d*Math.sin(turn*rad)>40)return null;
  // cruza por encima o por debajo: es otra carretera
  if(!opp&&it.lines.length&&!it.lines.some(l=>adiff(at(l,l.len).b,f.h)<=45))return null;
  const other=opp||it.bearing!=null&&adiff(it.bearing,f.h)>90;
  if(other&&it.sure)return null;
  return{it,d,road:false,quiet:other};
}

function onFix(p,v,h,acc,ts){
  const now=Date.now(),prev=fix;
  let age=(now-ts)/1000;if(!(age>=0&&age<5))age=0;  // relojes raros en algunos móviles
  if(prev&&now-prev.at<8000){
    const m=dist(prev.p,p),dt=(ts-prev.ts)/1000;
    if(v==null&&dt>.3)v=m/dt;
    if(h==null||Number.isNaN(h))h=m>Math.max(6,(acc||0)/3)?brg(prev.p,p):prev.h;
  }
  if(v==null)v=0;if(h==null||Number.isNaN(h))h=null;
  if(v<1.2&&prev)h=prev.h;
  fix={p,v,h,acc,ts,at:now-age*1000};
  const best=new Map();
  for(const it of near(p)){
    if(it.until&&it.until<now||!cfg.mob&&MOBILE.has(it.kind))continue;
    const m=measure(it,fix);
    if(!m)continue;
    const o=best.get(it.group);if(!o||m.d<o.d)best.set(it.group,m);
  }
  // un radar que se deja atrás
  for(const c of cand)if(!best.has(c.it.group)&&st(c.it.group).alerted&&c.d<150)passed(c);
  // en ruta: radares más lejos
  cand=[...best.values()].filter(c=>{if(c.gone){passed(c);return false}return true}).sort((a,b)=>a.d-b.d);
  for(const[k,s]of state)if(s.done&&now-s.done>18e4)state.delete(k);
  sections();onRoute();tick();camera();
}
const passed=c=>{const s=st(c.it.group);if(s.done)return;s.done=Date.now();if(c.it.kind==='gate'&&!sect)enter(c.it)};

function enter(g){sect={s:g.st,back:g.back,t0:fix.ts,a0:null,max:g.max}}
function sections(){
  insideMob=null;
  const inBox=s=>fix.p[0]>s.box[0]&&fix.p[0]<s.box[2]&&fix.p[1]>s.box[1]&&fix.p[1]<s.box[3];
  if(sect){
    const q=project(sect.s.line,fix.p);
    if(!q||q.off>120||!sect.s.road){if((sect.out=(sect.out||0)+1)>4)sect=null}
    else{
      sect.out=0;const a=sect.back?sect.s.line.len-q.along:q.along;
      if(sect.a0===null){sect.a0=a;sect.t0=fix.ts}
      const t=(fix.ts-sect.t0)/1000;if(t>4)sect.avg=(a-sect.a0)/t*3.6;
      sect.left=sect.s.line.len-a;
      if(sect.max&&sect.avg>sect.max+1&&Date.now()-(sect.said||0)>4e4){sect.said=Date.now();beep(1,660);say(`Media de ${Math.round(sect.avg)}. Límite ${sect.max}.`)}
      if(sect.left<15){say('Fin del radar de tramo.');for(const e of['#start','#end'])st(sect.s.id+e).done=Date.now();st(sect.s.id).done=Date.now();sect=null}
    }
  }
  if(cfg.mob&&fix.h!==null)for(const s of stretches)if(s.mob&&s.road&&inBox(s)){
    const q=project(s.line,fix.p,fix.h)||project(s.line,fix.p,(fix.h+180)%360);
    if(q&&q.off<30){insideMob=s;const x=st(s.id);if(!x.alerted&&!x.done){x.alerted=Date.now();x.done=Date.now();if(fix.v>3){beep(1,660);say('Tramo con radar móvil frecuente.')}}else if(x.done)x.done=Date.now();break}
  }
}

const label=it=>LABEL[it.kind];
function tick(){
  if(!running||!fix)return;
  const now=Date.now(),age=(now-fix.at)/1000,v=fix.v;
  const live=cand.map(c=>({...c,now:c.d-v*Math.min(age,c.road?15:3)})).filter(c=>!st(c.it.group).done);
  for(const c of live){
    const s=st(c.it.group),slow=v<1.5;
    if(c.now<=-15&&age>2){passed(c);continue}
    if(c.quiet||slow)continue;
    if(cfg.pre&&v>25&&!s.pre&&!s.alerted&&c.now<=1000&&c.now>cfg.dist+250&&!c.it.zone){s.pre=1;say(`${label(c.it)} en un kilómetro.`)}
    if(!s.alerted&&c.now<=cfg.dist+v*VOICE_LEAD){
      s.alerted=now;
      const m=Math.max(0,Math.round(c.now/50)*50),over=c.it.max&&v*3.6>c.it.max+2;
      beep(over?4:2,over?1040:880);
      say(`${label(c.it)}${m>=50?` a ${m} metros`:''}.${c.it.max?` Límite ${c.it.max}.`:''}${over?' Vas rápido.':''}`,true);
      navigator_.vibrate(over?[200,80,200]:150);
      log.push({id:c.it.id,kind:c.it.kind,d:c.now,at:now});
    }
  }
  draw(live,age);
}


/* ---------- Lo que usa la app ---------- */
let shown={};
const fmt=m=>m>=1000?(m/1000).toFixed(1).replace('.',',')+' km':Math.max(0,Math.round(m/10)*10)+' m';
function draw(live,age){
  const c=live.find(c=>st(c.it.group).alerted&&!c.quiet)||live.find(c=>!c.it.zone&&c.it.kind!=='mgate');
  const hot=!!c&&!!st(c.it.group).alerted&&!c.quiet;
  shown={kmh:age>6?-1:Math.round(fix.v*3.6),hot,dist:'',what:'',name:'',max:0,warn:age>6?'Sin señal GPS':fix.acc>60?'GPS poco preciso':''};
  if(c)Object.assign(shown,{dist:fmt(c.now),what:label(c.it)+(c.quiet?' (otro sentido)':''),name:c.it.name,max:c.it.max||0});
  else if(sect)Object.assign(shown,{dist:sect.avg?'Media '+Math.round(sect.avg):'',what:'Dentro del radar de tramo',name:sect.s.name,max:sect.max||0});
  else if(insideMob)Object.assign(shown,{dist:'Atento',what:'Tramo con radar móvil frecuente',name:insideMob.name,max:insideMob.max||0});
}
function appLoad(feed,roads){
  let r=null;try{r=JSON.parse(roads)}catch(e){}
  const f=JSON.parse(feed);if(!f.features||!f.features.length)throw Error('sin radares');
  build(f,r);return items.filter(i=>!i.hide&&!i.zone).length;
}
function appStart(d,pre,mob){cfg.dist=d;cfg.pre=pre;cfg.mob=mob;running=true;fix=null;cand=[];state.clear();sect=null;insideMob=null;shown={};log.length=0;sim=null}
function appStop(){running=false;sim=null;fix=null;cand=[];shown={}}
function appFix(la,lo,v,h,acc,ts){if(!sim)onFix([la,lo],v<0?null:v,h<0?null:h,acc,ts)}
function appStatus(){return JSON.stringify(shown)}
let sim=null;
function appSim(){
  const ok=items.filter(i=>i.kind==='fixed'&&i.max&&i.lines.some(l=>l.len>1000));if(!ok.length)return false;
  const it=ok[Math.floor(Math.random()*ok.length)],l=it.lines.find(l=>l.len>1000),e=at(l,l.len);
  sim={path:mkLine([...l.pts,move(l.pts[l.pts.length-1],e.b,400)]),v:(it.max+8)/3.6,from:0,t0:Date.now(),last:0};return true;
}
function appTick(){
  if(sim){const n=Date.now();if(n-sim.last>=1000){sim.last=n;const m=sim.from+sim.v*(n-sim.t0)/1000;if(m>=sim.path.len)return false;const q=at(sim.path,m);onFix(q.p,sim.v,q.b,5,n)}}
  tick();return true;
}
