/* R89 · HR Admin Recovery Monitor · read-only · retain R88 integration IDs */
(()=>{
"use strict";
const $=id=>document.getElementById("r88-"+id),num=new Intl.NumberFormat('th-TH',{maximumFractionDigits:0});
const fmt=n=>num.format(Number(n)||0),dayFmt=new Intl.DateTimeFormat('th-TH',{day:'2-digit',month:'short',year:'numeric',timeZone:'Asia/Bangkok'}),timeFmt=new Intl.DateTimeFormat('th-TH',{day:'2-digit',month:'short',hour:'2-digit',minute:'2-digit',second:'2-digit',timeZone:'Asia/Bangkok'});
let busy=false,hasData=false,timer=null,sessionKey="",generation=0,controller=null;
const thaiDate=x=>{if(!x)return '—';const d=new Date(x.length===10?x+'T12:00:00+07:00':x);return Number.isNaN(d.getTime())?'—':dayFmt.format(d)};
const thaiTime=x=>{if(!x)return '—';const d=new Date(x);return Number.isNaN(d.getTime())?'—':timeFmt.format(d)};
function bkkToday(){const parts=Object.fromEntries(new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date()).map(p=>[p.type,p.value]));return `${parts.year}-${parts.month}-${parts.day}`}
function isoDay(date){return date.toISOString().slice(0,10)}
function lastPastDay(){return isoDay(new Date(Date.parse(bkkToday()+'T00:00:00Z')-86400000))}
function chooseMonth(previous){const y=lastPastDay();const d=new Date(y+'T00:00:00Z');if(previous)d.setUTCMonth(d.getUTCMonth()-1,1);else d.setUTCDate(1);let start=isoDay(d);const end=previous?isoDay(new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+1,0))):y;$('start').value=start<'2026-11-01'?'2026-11-01':start;$('end').value=end}
function text(el,value){el.textContent=String(value??'—')}
function add(tag,parent,value,cls){const e=document.createElement(tag);if(cls)e.className=cls;if(value!==undefined)text(e,value);parent.appendChild(e);return e}
function clear(id){$(id).replaceChildren();return $(id)}
function kv(parent,label,value,cls){add('span',parent,label,'muted');add('span',parent,value,'value'+(cls?' '+cls:''))}
function row(parent,values){const tr=add('tr',parent);values.forEach(v=>add('td',tr,v));return tr}
function emptyRow(parent,cols,label){const tr=add('tr',parent);const td=add('td',tr,label,'muted');td.colSpan=cols}
function chip(id,label,ok){const e=$(id);e.className='chip '+(ok?'good':'warn');text(e,label)}
const laneName={PAIR:'คู่เวลาเข้า–ออก',IN:'เวลาเข้าด้านเดียว',OUT:'เวลาออกด้านเดียว'};
const statusName={VERIFIED:'ผ่าน Postcheck',PENDING_POSTCHECK:'รอ Postcheck',POSTCHECK_FAILED:'Postcheck ไม่ผ่าน',HOLD:'พักตรวจสอบ',HOLD_REVIEW:'พักตรวจหลักฐาน',HOLD_ROLLED_BACK:'ย้อนกลับแล้ว / รอตรวจสอบ',COMMITTED:'บันทึกแล้ว',succeeded:'สำเร็จ',failed:'ไม่สำเร็จ',running:'กำลังทำงาน',starting:'กำลังเริ่ม'};
function renderCompleteness(data){
 const c=data.completeness||{},a=c.audit_progress||{},s=data.summary||{},h=data.health||{},root=clear('completeness');
 const counts=['total','verified','pending','failed'];
 if(!counts.every(k=>typeof a[k]==='number'&&Number.isSafeInteger(a[k])&&a[k]>=0)||a.total!==a.verified+a.pending+a.failed)throw Error('Invalid R89 audit counts');
 const validPct=a.total>0&&typeof a.progress_pct==='number'&&Number.isFinite(a.progress_pct)&&a.progress_pct>=0&&a.progress_pct<=100;
 const knownBlocker=c.status==='INCOMPLETE_REVIEW'||c.status==='POSTCHECK_FAILED';
 const complete=c.whole_system_complete===true&&c.employee_scope_verified===true&&c.source_coverage_verified===true&&c.status==='COMPLETE'&&c.whole_system_progress_pct===100;
 const top=add('div',root,undefined,'r89-overview-head');const intro=add('div',top);
 add('div',intro,'RECOVERY COMPLETENESS','eyebrow');add('h2',intro,'สถานะการกู้คืนทั้งระบบ');
 const state=add('div',intro,complete?'กู้คืนครบทั้งระบบ':knownBlocker?'ยังไม่ครบถ้วน':'ยังยืนยันความครบถ้วนไม่ได้','r89-state '+(complete?'good':c.status==='POSTCHECK_FAILED'?'bad':'warn'));state.id='r89-state';
 add('p',intro,complete?'ผ่านเกณฑ์ความครบถ้วนทั้งหมด':'ยังไม่ยืนยันว่าครบทุกพนักงาน ทุกวัน และทุกแหล่งข้อมูล','note');
 const total=add('div',top,undefined,'r89-whole');add('span',total,'ความคืบหน้าทั้งระบบ','muted');add('strong',total,complete?'100%':'—','r89-system-pct');add('span',total,complete?'ยืนยันครบถ้วนแล้ว':'ยังไม่มีฐานจำนวนตกหล่นที่ยืนยันครบ','note');
 const progress=add('div',root,undefined,'r89-progress');const ph=add('div',progress,undefined,'r89-progress-head');const pl=add('div',ph);add('strong',pl,'ความคืบหน้าเฉพาะรายการที่เข้าสู่ Audit');add('div',pl,fmt(a.verified)+' / '+fmt(a.total)+' พนักงาน-วัน ผ่าน Postcheck','muted');
 const pctText=validPct?new Intl.NumberFormat('th-TH',{minimumFractionDigits:2,maximumFractionDigits:2}).format(a.progress_pct)+'%':'—';add('strong',ph,pctText,'r89-audit-pct');
 const track=add('div',progress,undefined,'r89-meter');track.setAttribute('role','progressbar');track.setAttribute('aria-label','ความคืบหน้าเฉพาะรายการใน Audit');if(validPct){track.setAttribute('aria-valuemin','0');track.setAttribute('aria-valuemax','100');track.setAttribute('aria-valuenow',String(a.progress_pct))};const bar=add('div',track);bar.style.width=(validPct?a.progress_pct:0)+'%';
 add('p',progress,'รอ Postcheck '+fmt(a.pending)+' · ไม่ผ่าน '+fmt(a.failed)+' · ไม่นับรายการที่ยังไม่เข้าสู่ Audit ในตัวหาร และไม่ใช่เปอร์เซ็นต์ทั้งระบบ','note');
 const grid=add('div',root,undefined,'r89-checkgrid');
 function check(label,value,ok,detail){const tile=add('div',grid,undefined,'r89-check');const left=add('div',tile);add('strong',left,label);if(detail)add('div',left,detail,'note');add('span',tile,value,'r89-check-value '+(ok?'good':'warn'))}
 const online=h.recovery_enabled===true&&h.cron_active===true&&h.gi_enabled===true&&h.gf_enabled===true;
 check('ระบบกู้คืนอัตโนมัติ',online?'เปิดใช้งาน':'ต้องตรวจสอบ',online,'Cron และ Worker');
 check('ตรวจครบทุกพนักงาน-วัน',c.employee_scope_verified===true?'ยืนยันแล้ว':'ยังไม่ยืนยัน',c.employee_scope_verified===true,'รวมกรณีที่ยังไม่มีแถว Attendance');
 check('ความครบถ้วนของแหล่งข้อมูล',c.source_coverage_verified===true?'ยืนยันแล้ว':'ยังไม่ยืนยัน',c.source_coverage_verified===true,'รวมข้อมูลมาช้า / ข้ามวัน');
 check('พบสัญญาณในช่วงจับเวลา',fmt(s.window_review),s.window_review===0,'ยังไม่ใช่ยอดตกหล่นที่ยืนยันแล้ว');
 check('Worklist ยังไม่มีแถว Attendance/Calc',fmt(s.raw_worklist_no_rows),s.raw_worklist_no_rows===0,'ต้องตรวจบริบทและสิทธิ์การทำงาน');
 check('เข้าเกณฑ์ R86 เบื้องต้น',fmt(c.r86_ready),c.r86_ready===0,'รอ Preview');
 check('R86 พักตรวจสอบ',fmt(c.r86_holds),c.r86_holds===0,'ต้องตรวจเงื่อนไขเพิ่มเติม');
 check('รอ Postcheck / ไม่ผ่าน',fmt(a.pending)+' / '+fmt(a.failed),a.pending===0&&a.failed===0,'ตรวจผลหลังบันทึก');
 check('พบ TextTime วันเดียวกัน รอตรวจบริบท',fmt(s.raw_same_day_only_review),s.raw_same_day_only_review===0,'อาจไม่ใช่เวลาของกะนั้น');
 check('ข้อมูลที่ต้องรักษาเดิม',fmt(s.protected_raw),s.protected_raw===0,'รับรอง / รอบปิด / ลา ไม่ฝืนแก้ไข');
 check('GF Pending / TextTime ยังไม่เสร็จ',fmt(s.gf_pending)+' / '+fmt(h.import_pending),s.gf_pending===0&&h.import_pending===0,'สถานะคิวประมวลผล');
 check('วันทำงานที่ไม่พบสัญญาณ Raw',fmt(s.workday_no_raw_signal),s.workday_no_raw_signal===0,'ยังสรุปเป็นขาดงานหรือตกหล่นไม่ได้');
 add('p',root,'ขอบเขต: '+thaiDate(data.start_date)+' – '+thaiDate(data.end_date)+' · ตัวชี้วัดแต่ละกลุ่มอาจซ้อนกัน ไม่ควรนำมาบวกเป็นยอดตกหล่นทั้งหมด ระบบจะไม่แสดง 100% ทั้งระบบจนกว่าจะมีผลยืนยันความครบถ้วนของพนักงาน-วันและแหล่งข้อมูล','r89-footnote');
}
function markCompletenessStale(){if(!hasData)return;const e=document.getElementById('r89-state');if(e){e.className='r89-state warn';text(e,'ข้อมูลครั้งก่อน · ยังไม่ได้ยืนยันสถานะล่าสุด')}}
function render(data){const s=data.summary||{},h=data.health||{},ds=Array.isArray(data.daily)?data.daily:[],ready=Array.isArray(data.r86_ready)?data.r86_ready:[],holds=Array.isArray(data.r86_holds)?data.r86_holds:[];
chip('recovery',h.recovery_enabled?'● Auto Recovery เปิดใช้งาน':'● Auto Recovery หยุด',h.recovery_enabled);chip('worker',h.gi_enabled&&h.gf_enabled?'● GI / GF เปิดใช้งาน':'● Worker ไม่พร้อม',h.gi_enabled&&h.gf_enabled);chip('cron',h.cron_active&&h.last_cron_run?.status==='succeeded'?'● Cron รอบล่าสุดสำเร็จ':h.cron_active?'● Cron เปิดใช้งาน':'● Cron หยุด',h.cron_active&&h.last_cron_run?.status==='succeeded');text($('asof'),(data.start_date && data.end_date ? thaiDate(data.start_date)+' – '+thaiDate(data.end_date)+' · ' : '')+'ข้อมูล ณ '+thaiTime(data.as_of)+' น.');
renderCompleteness(data);
const queueTotal=ready.reduce((a,x)=>a+Number(x.n||0),0);const cards=[['มี TextTime ในช่วงจับเวลา รอตรวจสอบ',s.window_review,'สัญญาณที่ยังไม่จับคู่ ไม่ใช่ยอดตกหล่นที่ยืนยันแล้ว','warn'],['กู้คืนผ่าน Postcheck',s.recovered_verified,'พนักงาน-วันไม่ซ้ำ จากชุด Audit ที่ติดตาม','good'],['เข้าเกณฑ์ R86 เบื้องต้น',queueTotal,'รายการที่พร้อมเข้าสู่ Preview',''],['รอ Postcheck',s.pending_postcheck,'ตรวจสอบความถูกต้องหลังบันทึก','warn'],['Attendance ว่างทั้งสองด้าน',s.blank_both,'รวมทุกบริบท เช่น วันหยุดและวันลา',''],['Attendance ขาดด้านเดียว',s.partial,'พบเวลาเข้า หรือเวลาออกเพียงด้านเดียว',''],['ต้องรักษาข้อมูลเดิม',s.protected_raw,'มีสัญญาณ TextTime แต่ติดเงื่อนไขรับรอง/รอบ/ลา',''],['Postcheck ไม่ผ่าน',s.postcheck_failed,'รายการที่ต้องตรวจสอบทันที',Number(s.postcheck_failed)>0?'bad':'good']];const kp=clear('kpis');cards.forEach(([label,v,hint,cls])=>{const c=add('article',kp,undefined,'card');add('div',c,label,'k');add('div',c,fmt(v),'v '+cls);add('div',c,hint,'hint')});
const hp=clear('health');kv(hp,'Cron ล่าสุด',statusName[h.last_cron_run?.status]||h.last_cron_run?.status||'ยังไม่พบ');kv(hp,'Cron เวลาเริ่มล่าสุด',thaiTime(h.last_cron_run?.started_at));kv(hp,'Cron R86 เวลาล่าสุด',thaiTime(h.last_r86_cron_run?.started_at));kv(hp,'Worker GI ล่าสุด',thaiTime(h.gi_last_tick_at));kv(hp,'สถานะ Worker GI',h.gi_last_status||'—');kv(hp,'จำนวนที่ Worker ทำวันนี้ / จำกัด',fmt(h.gi_daily_handled)+' / '+fmt(h.gi_daily_limit));kv(hp,'TextTime ที่ยังไม่เสร็จ',fmt(h.import_pending),h.import_pending?'warn':'good');kv(hp,'กู้คืนยืนยันล่าสุด',thaiTime(h.last_verified_at));
const qp=clear('queue');for(const l of ['PAIR','IN','OUT'])kv(qp,laneName[l],fmt(ready.find(x=>x.lane===l)?.n));kv(qp,'รวมเข้าเกณฑ์เบื้องต้น',fmt(queueTotal));kv(qp,'R86 พักตรวจสอบ',fmt(holds.reduce((a,x)=>a+Number(x.n||0),0)),'warn');kv(qp,'GF pending ในช่วงวันที่',fmt(s.gf_pending));kv(qp,'พบ TextTime วันเดียวกัน แต่ต้องตรวจบริบท',fmt(s.raw_same_day_only_review));kv(qp,'Worklist ยังไม่มีแถว Attendance/Calc',fmt(s.raw_worklist_no_rows));
const bp=clear('bars'),max=Math.max(1,...ds.map(x=>Number(x.window_review||0)+Number(x.recovered_verified||0)));ds.forEach(d=>{const r=add('div',bp,undefined,'barrow');add('span',r,String(d.work_date).slice(8,10));const track=add('div',r,undefined,'track');const u=add('div',track,undefined,'bar');u.style.width=(Number(d.window_review||0)/max*100)+'%';const v=add('div',track,undefined,'bar2');v.style.width=(Number(d.recovered_verified||0)/max*100)+'%';track.title='รอตรวจ '+fmt(d.window_review)+' / กู้คืน '+fmt(d.recovered_verified);add('span',r,fmt(d.window_review)+' / '+fmt(d.recovered_verified));});
const dp=clear('daily');ds.forEach(d=>row(dp,[thaiDate(d.work_date),...['complete_pair','blank_both','partial','window_review','raw_same_day_only_review','protected_raw','raw_worklist_no_rows','recovered_verified','pending_postcheck','postcheck_failed'].map(k=>fmt(d[k]))]));if(!ds.length)emptyRow(dp,11,'ไม่มีข้อมูล');
const lp=clear('lanes');(data.recovery_lanes||[]).forEach(x=>row(lp,[x.lane,statusName[x.status]||x.status,fmt(x.n)]));if(!lp.childElementCount)emptyRow(lp,3,'ไม่พบรายการกู้คืนในช่วงที่เลือก');const hp2=clear('holds');holds.forEach(x=>row(hp2,[laneName[x.lane]||x.lane,x.reason,fmt(x.n)]));if(!hp2.childElementCount)emptyRow(hp2,3,'ไม่มีรายการพักตรวจสอบ R86');
$('content').hidden=false;hasData=true;}
function notify(message,error){const e=$('notice');e.hidden=false;e.className='alert'+(error?' error':'');text(e,message)}

const PAGE="admin-attendance-recovery";
const app=()=>window.TimeClockApp;
function authorizedKey(){const s=app()?.state,p=s?.profile;if(!s?.client||!s?.session?.access_token||!s?.user?.id||!p?.is_active||p.must_change_password)return "";if(s.session.user?.id!==s.user.id||p.user_id!==s.user.id)return "";if(String(p._realRole||p.role||"").toUpperCase()!=="HR_ADMIN"||String(p.role||"").toUpperCase()!=="HR_ADMIN")return "";return String(s.user.id)}
function active(){return app()?.state?.currentPage===PAGE&&document.getElementById("page-"+PAGE)?.classList.contains("active")&&!document.getElementById("appShell")?.classList.contains("hidden")}
function setNav(show){for(const id of ["r88-nav","r88-admin-card"]){document.getElementById(id)?.classList.toggle("hidden",!show)}}
function stop(){clearInterval(timer);timer=null;generation++;controller?.abort();controller=null;busy=false;for(const id of ["refresh","current","previous","start","end"])if($(id))$(id).disabled=false}
function wipe(){stop();hasData=false;$("content").hidden=true;for(const id of ["completeness","kpis","health","queue","bars","daily","lanes","holds"])clear(id);for(const id of ["recovery","worker","cron","asof"])text($(id),"");notify("กรุณาเข้าสู่ระบบด้วย HR Admin",false)}
function sync(){const key=authorizedKey();if(key!==sessionKey){wipe();sessionKey=key;}setNav(!!key);if(!key&&app()?.state?.currentPage===PAGE){app()?.switchPage?.("dashboard");}}
async function load(){const key=authorizedKey();if(!key||!active()||busy)return;const s=$("start").value,e=$("end").value,n=(Date.parse(e)-Date.parse(s))/86400000;if(!s||!e||s<'2026-11-01'||e>lastPastDay()||n<0||n>30){notify("กรุณาเลือกช่วงย้อนหลังไม่เกิน 31 วัน ตั้งแต่ 1 พ.ย. 2569 และไม่รวมวันนี้",true);return;}const g=++generation;busy=true;$("refresh").disabled=true;$("current").disabled=true;$("previous").disabled=true;$("start").disabled=true;$("end").disabled=true;notify("กำลังอ่านข้อมูลล่าสุดจาก Production…",false);const ac=new AbortController();controller=ac;const timeout=setTimeout(()=>ac.abort(),45000);try{let request=app().state.client.rpc("ta_get_attendance_recovery_monitor_r89",{p_start_date:s,p_end_date:e});if(typeof request.abortSignal==="function")request=request.abortSignal(ac.signal);const {data,error}=await request;if(g!==generation||key!==authorizedKey()||!active())return;if(error){if(["42501","PGRST301","PGRST302"].includes(String(error.code))){hasData=false;$("content").hidden=true;notify("เซสชันหมดอายุหรือไม่มีสิทธิ์ HR Admin กรุณาเข้าสู่ระบบใหม่",true);return;}throw error;}if(data?.version!=="R89"||!data.summary||!data.completeness)throw Error("Unexpected response");render(data);$("notice").hidden=true;}catch(err){if(g!==generation||key!==authorizedKey()||!active())return;markCompletenessStale();notify((ac.signal.aborted?"การอ่านข้อมูลเกินเวลาที่กำหนด":"ไม่สามารถโหลดข้อมูล Monitor ได้")+(hasData?" · แสดงข้อมูลครั้งก่อน":"")+" กรุณาลองรีเฟรชอีกครั้ง",true);}finally{clearTimeout(timeout);if(g===generation){controller=null;busy=false;for(const id of ["refresh","current","previous","start","end"])$(id).disabled=false;}}}
function restartTimer(){clearInterval(timer);timer=null;if($("auto").checked&&active()&&authorizedKey())timer=setInterval(()=>{if(document.visibilityState==="visible"&&active())load()},300000)}
function activate(){sync();if(!authorizedKey()||!active())return;$("start").max=$("end").max=lastPastDay();if(!$("start").value||!$("end").value)chooseMonth(false);restartTimer();load()}
function deactivate(){stop();for(const id of ["refresh","current","previous","start","end"])$(id).disabled=false;}
function init(){ $("start").max=$("end").max=lastPastDay();chooseMonth(false);$("current").addEventListener("click",()=>{chooseMonth(false);load()});$("previous").addEventListener("click",()=>{chooseMonth(true);load()});$("refresh").addEventListener("click",load);$("auto").addEventListener("change",restartTimer);sync();}
window.TimeClockAttendanceRecoveryR88={activate,deactivate,sync,load,isAuthorized:()=>!!authorizedKey()};
document.addEventListener("timeclock:profile-ready",sync);document.addEventListener("timeclock:effective-role-changed",sync);window.addEventListener("ta:session-ready",sync);window.addEventListener("timeclock:auth-refreshed",sync);window.addEventListener("timeclock:auth-signed-out",()=>{sessionKey="";wipe();setNav(false);});document.addEventListener("visibilitychange",()=>{if(document.visibilityState==="visible")sync()});if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",init,{once:true});else init();

})();
