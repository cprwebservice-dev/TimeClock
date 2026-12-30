/* R302 · exact disjoint R98 date batches + full-range distinct-code triage. */
/* R301 · bounded sequential reads, timeout-only splitting, fast base monitor first. */
/* R245 · distinguish current preliminary evaluation within R153 context review; audit progress unchanged. */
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

/* R153 · current recovery inventory, independent of legacy audit monitor. */
const R153_SUM_KEYS=['requested_days','mature_days','master_employee_days','audit_verified','verified_current','window_review','context_review','additional_punch_review','gf_pending','postcheck_failed','postcheck_pending','protected','outside_master_review','master_no_rows_no_signal','one_row_missing','incomplete_no_evaluation','missing_evaluated','independent_fresh_days','independent_mismatch_days','csv_mode_conflict_receipts'];
const R153_REVIEW_KEYS=['window_review','context_review','additional_punch_review','gf_pending','postcheck_failed','postcheck_pending'];
const r153ValidNumber=n=>typeof n==='number'&&Number.isSafeInteger(n)&&n>=0;
function datePlusR153(d,n){return isoDay(new Date(Date.parse(d+'T00:00:00Z')+n*86400000))}
function r153Panel(){
 let p=document.getElementById('r153-completion');
 if(!p){p=document.createElement('section');p.id='r153-completion';p.className='panel r89-overview';p.setAttribute('aria-label','ผลตรวจการกู้คืน Attendance ล่าสุด');p.setAttribute('aria-live','polite');$('content').before(p);}
 return p;
}
function hideR153(){const p=document.getElementById('r153-completion');if(p){p.replaceChildren();p.hidden=true}}
function r153Message(message,kind='warn'){
 const p=r153Panel();p.hidden=false;p.replaceChildren();
 add('h2',p,'ผลตรวจการกู้คืน Attendance · R153');add('p',p,message,'r89-state '+kind);
}
function mergeR153(parts,s,e){
 const summary=Object.fromEntries(R153_SUM_KEYS.map(k=>[k,0]));let cursor=s,selected=0;
 summary.import_pending=0;summary.active_jobs=7;summary.recent_cron_failures=0;
 summary.context_evaluated_current=0;let evaluationContextAvailable=true;
 const daily=[],times=[],states=[];
 for(const part of parts){
   const a=part?.summary;
   if(part?.version!=='R153'||part.unit!=='EMPLOYEE_DAY'||!a||part.start_date!==cursor||part.end_date<part.start_date||part.end_date>e||
      !Array.isArray(part.daily)||!R153_SUM_KEYS.concat(['remaining','tracked_total','import_pending','active_jobs','recent_cron_failures']).every(k=>r153ValidNumber(a[k]))||
      a.mature_days>a.requested_days||a.remaining!==R153_REVIEW_KEYS.reduce((n,k)=>n+a[k],0)||a.tracked_total!==a.verified_current+a.remaining)throw Error('Invalid R153 result');
   const len=(Date.parse(part.end_date)-Date.parse(part.start_date))/86400000+1;
   if(!Number.isSafeInteger(len)||len<1||len>7||part.selected_days!==len||part.daily.length!==a.requested_days||a.requested_days>len)throw Error('Invalid R153 range');
   for(const x of part.daily){
     if(typeof x.work_date!=='string'||x.work_date<part.start_date||x.work_date>part.end_date||typeof x.mature!=='boolean'||daily.some(y=>y.work_date===x.work_date)||
        !R153_REVIEW_KEYS.concat(['verified_current','protected','outside_master_review','master_no_rows_no_signal','incomplete_no_evaluation','one_row_missing']).every(k=>r153ValidNumber(x[k])))throw Error('Invalid R153 day');
     daily.push(x);
   }
   if(part.daily.filter(x=>x.mature).length!==a.mature_days)throw Error('R153 maturity mismatch');
   // R245 is additive: preserve the R153 audit denominator and require parity before displaying the split.
   if(a.context_evaluated_current==null){evaluationContextAvailable=false;}
   else {
     if(!r153ValidNumber(a.context_evaluated_current)||a.context_evaluated_current>a.context_review||a.context_review_without_current_evaluation!==a.context_review-a.context_evaluated_current||a.pending_excluding_current_evaluation_context!==a.remaining-a.context_evaluated_current||!part.daily.every(x=>r153ValidNumber(x.context_evaluated_current)&&x.context_evaluated_current<=x.context_review)||part.daily.reduce((n,x)=>n+x.context_evaluated_current,0)!==a.context_evaluated_current)throw Error('Invalid R245 evaluation context');
     summary.context_evaluated_current+=a.context_evaluated_current;
   }
   for(const k of R153_SUM_KEYS)summary[k]+=a[k];
   summary.import_pending=Math.max(summary.import_pending,a.import_pending);
   summary.active_jobs=Math.min(summary.active_jobs,a.active_jobs);
   summary.recent_cron_failures=Math.max(summary.recent_cron_failures,a.recent_cron_failures);
   selected+=len;states.push(a.status);if(!Number.isFinite(Date.parse(part.as_of)))throw Error('Invalid R153 time');times.push(part.as_of);cursor=datePlusR153(part.end_date,1);
 }
 if(cursor!==datePlusR153(e,1)||!parts.length)throw Error('Incomplete R153 range');
 summary.remaining=R153_REVIEW_KEYS.reduce((n,k)=>n+summary[k],0);summary.tracked_total=summary.verified_current+summary.remaining;
 summary.progress_pct=summary.tracked_total>0?100*summary.verified_current/summary.tracked_total:null;
 const checkedScopeClear=selected===summary.requested_days&&selected===summary.mature_days&&states.every(x=>x==='CHECKED_SCOPE_CLEAR')&&summary.remaining===0&&summary.protected===0&&summary.outside_master_review===0&&summary.master_no_rows_no_signal===0&&summary.one_row_missing===0&&summary.incomplete_no_evaluation===0&&summary.import_pending===0&&summary.active_jobs===7&&summary.recent_cron_failures===0&&summary.independent_fresh_days===summary.mature_days&&summary.independent_mismatch_days===0&&summary.csv_mode_conflict_receipts===0;
 return {start:s,end:e,summary,selected,daily,oldest:times.sort()[0],latest:times[times.length-1],checkedScopeClear,evaluationContextAvailable};
}
// R302: combine disjoint date batches. Do not sum distinct employee codes across batches;
// the full-range triage RPC reads those exact distinct counts once under the same HR guard.
const R302_DAILY_KEYS=['total_employee_days','complete_pair','blank_both','partial','missing_aw','missing_calc','raw_same_day','window_review','raw_same_day_only_review','protected_raw','workday_no_raw_signal','offday_raw_review','gf_pending','raw_worklist_no_rows','recovered_verified','pending_postcheck','postcheck_failed'];
const R302_CSV_KEYS=['total_rows','inserted_rows','duplicate_rows','held_rows','unmatched_rows'];
function mergeR98R302(parts,meta,s,e){
 if(!parts.length||meta?.version!=='R302_META'||meta.start_date!==s||meta.end_date!==e||meta.triage?.version!=='R98'||!Number.isFinite(Date.parse(meta.as_of)))throw Error('Invalid R302 meta');
 const summary=Object.fromEntries(R302_DAILY_KEYS.map(k=>[k,0])),csv=Object.fromEntries(R302_CSV_KEYS.map(k=>[k,0])),audit={total:0,verified:0,pending:0,failed:0};
 const daily=[],times=[],lanes=new Map(),ready=new Map(),holds=new Map(),states=[];
 let cursor=s,health=null,latestBatch=null,lastVerified=null,maxPending=0,readyTotal=0,holdsTotal=0;
 const latest=(a,b)=>!a?b||null:!b?a:Date.parse(a)>=Date.parse(b)?a:b;
 const addGroup=(map,rows,keys)=>{if(!Array.isArray(rows))throw Error('Invalid R302 group');for(const x of rows){if(!keys.every(k=>typeof x[k]==='string')||!r153ValidNumber(x.n))throw Error('Invalid R302 row');const key=JSON.stringify(keys.map(k=>x[k])),old=map.get(key);if(old){old.n+=x.n;if('last_attempt_at'in x)old.last_attempt_at=latest(old.last_attempt_at,x.last_attempt_at);if('last_verified_at'in x)old.last_verified_at=latest(old.last_verified_at,x.last_verified_at);}else map.set(key,{...x});}};
 for(const part of parts){
   if(part?.version!=='R98'||part.unit!=='EMPLOYEE_DAY'||part.start_date!==cursor||part.end_date<cursor||part.end_date>e||!Number.isFinite(Date.parse(part.as_of))||!part.summary||!part.completeness||!part.health||!part.csv_intake||part.triage?.version!=='R98'||!Array.isArray(part.daily))throw Error('Invalid R302 part');
   const len=Math.round((Date.parse(part.end_date)-Date.parse(cursor))/86400000)+1;
   if(len<1||len>5||part.daily.length!==len)throw Error('Invalid R302 date coverage');
   for(let i=0;i<len;i++){const x=part.daily[i];if(x.work_date!==datePlusR153(cursor,i)||!R302_DAILY_KEYS.every(k=>r153ValidNumber(x[k])))throw Error('Invalid R302 date row');daily.push(x);}
   for(const k of R302_DAILY_KEYS){const n=part.daily.reduce((a,x)=>a+x[k],0);if(!r153ValidNumber(part.summary[k])||n!==part.summary[k])throw Error('Invalid R302 daily parity');summary[k]+=n;}
   const c=part.completeness,a=c.audit_progress,h=part.health;
   if(!a||!Object.keys(audit).every(k=>r153ValidNumber(a[k]))||a.total!==a.verified+a.pending+a.failed||!r153ValidNumber(c.r86_ready)||!r153ValidNumber(c.r86_holds)||!r153ValidNumber(h.import_pending)||!['POSTCHECK_FAILED','INCOMPLETE_REVIEW','UNVERIFIED_COVERAGE','COMPLETE'].includes(c.status))throw Error('Invalid R302 audit');
   for(const k of Object.keys(audit))audit[k]+=a[k];
   addGroup(lanes,part.recovery_lanes,['lane','status']);addGroup(ready,part.r86_ready,['lane']);addGroup(holds,part.r86_holds,['lane','status','reason']);
   if(part.r86_ready.reduce((n,x)=>n+x.n,0)!==c.r86_ready||part.r86_holds.reduce((n,x)=>n+x.n,0)!==c.r86_holds)throw Error('Invalid R302 queue parity');
   readyTotal+=c.r86_ready;holdsTotal+=c.r86_holds;states.push(c.status);maxPending=Math.max(maxPending,h.import_pending);lastVerified=latest(lastVerified,h.last_verified_at);
   health={...h};
   for(const k of R302_CSV_KEYS){if(!r153ValidNumber(part.csv_intake[k]))throw Error('Invalid R302 CSV');csv[k]+=part.csv_intake[k];}
   const cb=part.csv_intake.latest_finished_batch;
   if(cb&&(!latestBatch||Date.parse(cb.finished_at)>Date.parse(latestBatch.finished_at)))latestBatch=cb;
   times.push(part.as_of);cursor=datePlusR153(part.end_date,1);
 }
 if(cursor!==datePlusR153(e,1))throw Error('Incomplete R302 scope');
 const status=audit.failed>0||states.includes('POSTCHECK_FAILED')?'POSTCHECK_FAILED':states.includes('INCOMPLETE_REVIEW')||maxPending>0?'INCOMPLETE_REVIEW':'UNVERIFIED_COVERAGE';
 health.import_pending=maxPending;health.last_verified_at=lastVerified;
 times.push(meta.as_of);times.sort();
 return {version:'R98',unit:'EMPLOYEE_DAY',start_date:s,end_date:e,scan_from:times[0],as_of:times.at(-1),coverage_finalized:false,summary,daily,
 recovery_lanes:[...lanes.values()].sort((a,b)=>a.lane.localeCompare(b.lane)||a.status.localeCompare(b.status)),
 r86_ready:[...ready.values()].sort((a,b)=>a.lane.localeCompare(b.lane)),r86_holds:[...holds.values()].sort((a,b)=>b.n-a.n),health,
 completeness:{status,scope:'SELECTED_DATE_RANGE',employee_scope_verified:false,source_coverage_verified:false,whole_system_progress_pct:null,whole_system_complete:false,outstanding_signals:status!=='UNVERIFIED_COVERAGE',
 audit_progress:{...audit,progress_pct:audit.total?Math.round(10000*audit.verified/audit.total)/100:null,basis:'DISTINCT_EMPLOYEE_DAY_AUDIT_POSTCHECK_STATES'},r86_ready:readyTotal,r86_holds:holdsTotal,coverage_note:'FULL_EMPLOYEE_DAY_INVENTORY_AND_SOURCE_COVERAGE_NOT_YET_CERTIFIED'},
 csv_intake:{...csv,unit:'CSV_SOURCE_ROW',basis:'R90_RECEIPTS_ONLY',latest_finished_batch:latestBatch,held_records_are_historical_review_receipts:true},triage:meta.triage};
}
async function loadR98R302(s,e,ac,key,g){
 const parts=[],total=Math.round((Date.parse(e)-Date.parse(s))/86400000)+1;let checked=0;
 const current=()=>!ac.signal.aborted&&g===generation&&key===authorizedKey()&&active();
 async function rpc(name,start,end){if(!current())throw Error('R302 cancelled');let request=app().state.client.rpc(name,{p_start_date:start,p_end_date:end});if(typeof request.abortSignal==='function')request=request.abortSignal(ac.signal);const result=await request;if(!current())throw Error('R302 cancelled');return result;}
 async function readPart(start,end){
   const {data,error}=await rpc('ta_get_attendance_recovery_monitor_r98',start,end);
   if(error){
     if(String(error.code)==='57014'&&start<end){const n=Math.round((Date.parse(end)-Date.parse(start))/86400000)+1,mid=datePlusR153(start,Math.floor((n-1)/2));await readPart(start,mid);await readPart(datePlusR153(mid,1),end);return;}
     throw error;
   }
   parts.push(data);checked+=Math.round((Date.parse(end)-Date.parse(start))/86400000)+1;
   notify('กำลังอ่าน Monitor ล่าสุด '+checked+' / '+total+' วัน · ยังไม่สรุปยอดจนกว่าจะอ่านครบ',false);
 }
 for(let start=s;start<=e;){const end=[datePlusR153(start,4),e].sort()[0];await readPart(start,end);start=datePlusR153(end,1);}
 const {data:meta,error}=await rpc('ta_get_attendance_recovery_monitor_meta_r302',s,e);if(error)throw error;
 return mergeR98R302(parts,meta,s,e);
}
async function loadR153(s,e,ac,key,g){
 const parts=[],total=Math.round((Date.parse(e)-Date.parse(s))/86400000)+1;
 let checked=0;
 function isCurrent(){return !ac.signal.aborted&&g===generation&&key===authorizedKey()&&active();}
 async function readPart(start,end){
   if(!isCurrent())throw Error('R153 cancelled');
   let request=app().state.client.rpc('ta_get_attendance_recovery_completion_r153',{p_start_date:start,p_end_date:end});
   if(typeof request.abortSignal==='function')request=request.abortSignal(ac.signal);
   const {data,error}=await request;
   if(!isCurrent())throw Error('R153 cancelled');
   if(error){
     // Split only a confirmed PostgreSQL statement timeout; do not retry authorization or data errors.
     if(String(error.code)==='57014'&&start<end){
       const days=Math.round((Date.parse(end)-Date.parse(start))/86400000)+1;
       const middle=datePlusR153(start,Math.floor((days-1)/2));
       await readPart(start,middle);await readPart(datePlusR153(middle,1),end);return;
     }
     throw error;
   }
   parts.push(data);checked+=Math.round((Date.parse(end)-Date.parse(start))/86400000)+1;
   r153Message('กำลังตรวจข้อมูลล่าสุด '+checked+' / '+total+' วัน · ยังไม่สรุปยอดจนกว่าจะตรวจครบ');
 }
 for(let start=s;start<=e;){
   const end=[datePlusR153(start,2),e].sort()[0];
   await readPart(start,end);start=datePlusR153(end,1);
 }
 return mergeR153(parts,s,e);
}
function renderR153(report){
 const a=report.summary,p=r153Panel();p.hidden=false;p.replaceChildren();
 const top=add('div',p,undefined,'r89-overview-head'),intro=add('div',top);
 add('h2',intro,'ผลตรวจการกู้คืน Attendance ล่าสุด');
 const state=report.checkedScopeClear?'ไม่พบรายการค้างในขอบเขตที่ตรวจ':a.mature_days===0?'ยังไม่มีวันที่ตรวจครบจากต้นทาง':a.remaining>0?'ยังมีรายการรอตรวจสอบ':'ยังยืนยันความครบถ้วนไม่ได้';
 add('div',intro,state,'r89-state '+(report.checkedScopeClear?'good':'warn'));
 add('p',intro,thaiDate(report.start)+' – '+thaiDate(report.end)+' · ตรวจ '+fmt(a.mature_days)+' / '+fmt(a.requested_days)+' วัน Production ที่มี TextTime วันนั้นและวันถัดไปผ่านการตรวจ · '+thaiTime(report.oldest)+' – '+thaiTime(report.latest),'note');
 const hero=add('div',top,undefined,'r89-whole');add('span',hero,'รายการรอตรวจจากหลักฐาน','muted');add('strong',hero,a.mature_days?fmt(a.remaining):'—','r89-system-pct');add('span',hero,'พนักงาน-วัน ไม่ซ้ำ · ไม่ใช่ยอดขาดงาน','note');
 const progress=add('div',p,undefined,'r89-progress'),head=add('div',progress,undefined,'r89-progress-head'),l=add('div',head);
 add('strong',l,'ความคืบหน้ากลุ่มที่ตรวจพบ');add('div',l,'กู้คืน/สร้างบริบทที่ผ่าน Audit และไม่พบรายการตรวจซ้ำ '+fmt(a.verified_current)+' / '+fmt(a.tracked_total)+' พนักงาน-วัน','muted');
 const pct=a.progress_pct;add('strong',head,pct==null?'—':new Intl.NumberFormat('th-TH',{maximumFractionDigits:2}).format(pct)+'%','r89-audit-pct');
 const meter=add('div',progress,undefined,'r89-meter');meter.setAttribute('role','progressbar');meter.setAttribute('aria-label','ความคืบหน้าเฉพาะกลุ่มที่ตรวจพบ');if(pct!=null){meter.setAttribute('aria-valuemin','0');meter.setAttribute('aria-valuemax','100');meter.setAttribute('aria-valuenow',String(pct));}const bar=add('div',meter);bar.style.width=(pct??0)+'%';
 add('p',progress,'ฐาน = รายการ Audit ที่ยังสอดคล้องกับข้อมูลปัจจุบัน + รายการรอตรวจในกลุ่มกู้คืน (ไม่นับซ้ำและแยกข้อมูลที่ป้องกัน/นอก Master) · ฐานเปลี่ยนเมื่อมีหลักฐานใหม่ ไม่ใช่เปอร์เซ็นต์รับรองทั้งระบบ','note');
 const grid=add('div',p,undefined,'r89-checkgrid');
 function tile(label,value,detail,tone){const t=add('div',grid,undefined,'r89-check'),x=add('div',t);add('strong',x,label);if(detail)add('div',x,detail,'note');add('span',t,a.mature_days?fmt(value):'—','r89-check-value '+(tone||''));}
 tile('ขอบเขตพนักงาน-วันที่ตรวจ',a.master_employee_days,'ตาม Employee Master และวันที่มีไฟล์วันนั้น/วันถัดไปผ่านการตรวจ');
 tile('มี Audit ผ่าน Postcheck (สะสม)',a.audit_verified,'รวม Audit รุ่นเดิมและ R138–R152 แบบไม่ซ้ำ; อาจมีหลักฐานใหม่ที่ต้องตรวจอีก','good');
 tile('พบเวลาในช่วงจับเวลา',a.window_review,'มีหลักฐานให้ตรวจ endpoint ที่ขาด ไม่ถือว่าตกหล่นยืนยันแล้ว',a.window_review?'warn':'good');
 tile('รอตรวจบริบทกะ/แถว Attendance (รวม)',a.context_review,'รวมวันไม่มีแถว หลักฐานนอกช่วงจับเวลา และ Audit ที่ยังไม่สอดคล้อง',a.context_review?'warn':'good');
 if(report.evaluationContextAvailable){
   tile('ในกลุ่มนี้: มีผลประเมินล่าสุดสอดคล้อง',a.context_evaluated_current,'ผล TextTime เบื้องต้นตรงกับข้อมูลและไฟล์ที่ตรวจ ไม่ใช่การรับรองเวลา และไม่เพิ่มยอด Audit','good');
   tile('รอตรวจบริบทอื่น',a.context_review-a.context_evaluated_current,'ยังไม่พบผลประเมินล่าสุดที่เข้าเกณฑ์แยกกลุ่ม',a.context_review>a.context_evaluated_current?'warn':'good');
   tile('รอตรวจรวมหลังแยกกลุ่มประเมินแล้ว',a.remaining-a.context_evaluated_current,'เพื่อจัดลำดับงาน; ไม่เปลี่ยนเปอร์เซ็นต์กู้คืน R153',a.remaining>a.context_evaluated_current?'warn':'good');
 }
 tile('มีเวลาเพิ่ม อาจต้องประเมินใหม่',a.additional_punch_review,'พบหลักฐานในหน้าต่างจับเวลาของคู่ที่มีอยู่',a.additional_punch_review?'warn':'good');
 tile('GF Pending เข้าเกณฑ์',a.gf_pending,'เฉพาะวันที่ผ่านการตรวจไฟล์วันถัดไป',a.gf_pending?'warn':'good');
 tile('รอ Postcheck',a.postcheck_pending,'ผลหลังบันทึกยังไม่ผ่านการยืนยัน',a.postcheck_pending?'warn':'good');
 tile('Postcheck ไม่ผ่าน',a.postcheck_failed,'ต้องตรวจข้อผิดพลาด',a.postcheck_failed?'warn':'good');
 tile('ข้อมูลที่ต้องรักษาเดิม',a.protected,'แยกจากคิวกู้คืน: รับรองแล้ว รอบปิด ลา หรือเงื่อนไขป้องกัน');
 tile('หลักฐานนอก Master ตามวันทำงาน',a.outside_master_review,'แยกจากคิวของพนักงานที่อยู่ในขอบเขต ต้องตรวจรหัส/วันเริ่มงาน');
 tile('ไม่มีทั้ง 2 แถวและไม่พบสัญญาณ',a.master_no_rows_no_signal,'ยังต้องแยกวันทำงาน/วันหยุด/วันลา ไม่ใช่ยอดตกหล่น');
 tile('มี Attendance หรือ Calculation เพียงตารางเดียว',a.one_row_missing,'ต้องตรวจความครบถ้วนของบริบท',a.one_row_missing?'warn':'good');
 tile('วันทำงานไม่ครบและยังไม่มีผลประเมิน',a.incomplete_no_evaluation,'ไม่พบหลักฐานในหน้าต่างและไม่มีผล R95 หรือ ABSENT',a.incomplete_no_evaluation?'warn':'good');
 tile('เวลาไม่ครบแต่มีผลประเมินล่าสุด',a.missing_evaluated,'ไม่จัดเป็นยอดตกหล่นเพียงเพราะไม่มีรูดบัตร');
 tile('CSV ทิศทางขัดแย้ง (แถว)',a.csv_mode_conflict_receipts,'หลักฐานพักตรวจตามวันที่ลงเวลา แยกหน่วยจากพนักงาน-วัน',a.csv_mode_conflict_receipts?'warn':'good');
 const warnings=[];
 if(a.requested_days<report.selected)warnings.push('มี '+fmt(report.selected-a.requested_days)+' วันก่อนเริ่ม Production');
 if(a.mature_days<a.requested_days)warnings.push('รอไฟล์วันนั้น/วันถัดไป '+fmt(a.requested_days-a.mature_days)+' วัน');
 if(a.independent_fresh_days<a.mature_days)warnings.push('ผลตรวจอิสระ R91 เกิน 24 ชม. หรือยังไม่มา '+fmt(a.mature_days-a.independent_fresh_days)+' วัน');
 if(a.independent_mismatch_days)warnings.push('ผลตรวจ R91 พบ View ไม่ตรง '+fmt(a.independent_mismatch_days)+' วัน');
 if(a.import_pending)warnings.push('TextTime รอประมวลผล '+fmt(a.import_pending)+' ไฟล์');
 if(a.active_jobs!==7||a.recent_cron_failures)warnings.push('ต้องตรวจสุขภาพ Cron/Worker (เปิด '+fmt(a.active_jobs)+' / 7 งาน, ล้มเหลว 30 นาทีล่าสุด '+fmt(a.recent_cron_failures)+' รอบ)');
 if(warnings.length)add('p',p,warnings.join(' · '),'note');
 const wrap=add('div',p);wrap.style.overflowX='auto';const table=add('table',wrap),thead=add('thead',table),tr=add('tr',thead);table.style.minWidth='900px';
 ['วันทำงาน','ไฟล์ครบ','Audit ผ่านปัจจุบัน','รอตรวจรวม','พบในช่วงจับเวลา','รอตรวจบริบท','GF / Postcheck','รักษาข้อมูลเดิม','นอก Master'].forEach(v=>add('th',tr,v));
 const body=add('tbody',table);for(const d of report.daily){
   if(!d.mature){row(body,[thaiDate(d.work_date),'รอไฟล์','—','—','—','—','—','—','—']);continue;}
   const pending=R153_REVIEW_KEYS.reduce((n,k)=>n+d[k],0);
   row(body,[thaiDate(d.work_date),'ครบ',fmt(d.verified_current),fmt(pending),fmt(d.window_review),fmt(d.context_review+d.additional_punch_review),fmt(d.gf_pending+d.postcheck_pending+d.postcheck_failed),fmt(d.protected),fmt(d.outside_master_review)]);
 }
 add('p',p,'R153 อ่านข้อมูลปัจจุบันแบบแบ่งช่วงไม่เกิน 7 วันต่อคำขอ · ข้อมูลแต่ละช่วงอาจตรวจคนละเวลา · เมื่อไม่พบรายการค้างยังต้องทดสอบ TextTime/CSV รอบใหม่และ Web/Portal ก่อนรับรอง End-to-End','r89-footnote');
}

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
 check('วันทำงานที่ไม่พบสัญญาณ Raw',fmt(s.workday_no_raw_signal),s.workday_no_raw_signal===0,'ต้องตรวจเกณฑ์ความครบถ้วน ดูผลประเมิน R95 แยกต่างหาก');
 const csv=data.csv_intake||{};const csvGrid=add('div',root,undefined,'r89-progress');const ch=add('div',csvGrid,undefined,'r89-progress-head');add('strong',ch,'การนำเข้า CSV · R90A');add('span',ch,'หน่วย: แถว CSV','muted');const cv=add('div',csvGrid,undefined,'r89-checkgrid');
 function csvTile(label,value,detail){const tile=add('div',cv,undefined,'r89-check');const left=add('div',tile);add('strong',left,label);add('div',left,detail,'note');add('span',tile,fmt(value),'r89-check-value');}
 csvTile('แถวที่รับเข้า R90A',csv.total_rows,'ตามวันที่ลงเวลาในช่วงที่เลือก');csvTile('เพิ่มเวลาใหม่',csv.inserted_rows,'Worker จะประมวลผลตามคิว');csvTile('รายการซ้ำ',csv.duplicate_rows,'ไม่เพิ่มข้อมูลเวลาเดิม');csvTile('บันทึกพักตรวจสอบ',csv.held_rows,'จำนวนหลักฐานที่ถูกพัก ไม่ใช่ยอดค้างที่ยืนยันแล้ว');csvTile('ไม่พบพนักงาน',csv.unmatched_rows,'ตรวจ Employee Master');
 const cb=csv.latest_finished_batch;add('p',csvGrid,cb?'Batch R90A ล่าสุด '+thaiTime(cb.finished_at)+' น. · ส่งกลับเข้าคิวเพิ่ม '+fmt(cb.requeued_employee_days)+' พนักงาน-วัน · พัก '+fmt(cb.held_rows)+' แถว (อาจอยู่นอกช่วงวันที่เลือก)':'ยังไม่พบ Batch CSV ที่เสร็จผ่าน R90A','note');add('p',csvGrid,'นับเฉพาะหลักฐาน CSV ที่ผ่าน R90A ไม่รวมไฟล์เก่าก่อนติดตั้ง และไม่ใช้สถานะนำเข้าสรุปว่า Attendance กู้คืนครบ','note');
 add('p',root,'ขอบเขต: '+thaiDate(data.start_date)+' – '+thaiDate(data.end_date)+' · ตัวชี้วัดแต่ละกลุ่มอาจซ้อนกัน ไม่ควรนำมาบวกเป็นยอดตกหล่นทั้งหมด ระบบจะไม่แสดง 100% ทั้งระบบจนกว่าจะมีผลยืนยันความครบถ้วนของพนักงาน-วันและแหล่งข้อมูล','r89-footnote');
}
function renderTriage(data){
 const d=data.triage;if(d?.version!=='R98')throw Error('Invalid R98 triage');
 const e=d.provisional_snapshot||{},c=d.csv_review||{},p=d.pending_gf||{},j=d.recovery_job||{},v=d.evaluation_job||{};
 const root=$('completeness'),panel=add('div',root,undefined,'r89-progress');panel.id='r98-triage';root.insertBefore(panel,root.children[2]||null);
 const head=add('div',panel,undefined,'r89-progress-head');const intro=add('div',head);add('strong',intro,'รายการที่ดำเนินการได้ระหว่างรอ Worker');add('div',intro,'แยกผลประเมินเบื้องต้น ข้อมูล CSV ที่ต้องตรวจ และรายการที่มีสิทธิ์ประมวลผล','muted');
 const exp=add('button',head,'ส่งออกรายการ CSV ที่ต้องตรวจ','btn');exp.type='button';exp.id='r98-download-review';exp.disabled=Number(c.unmatched_rows||0)+Number(c.conflict_rows||0)===0;exp.addEventListener('click',()=>downloadReviewR98(exp,data.start_date,data.end_date));
 const grid=add('div',panel,undefined,'r89-checkgrid');
 function tile(label,value,detail,tone=''){const t=add('div',grid,undefined,'r89-check');const l=add('div',t);add('strong',l,label);add('div',l,detail,'note');add('span',t,value,'r89-check-value'+(tone?' '+tone:''));}
 const hasSnapshot=Number(e.checked_days)>0;
 tile('ขาดงานเบื้องต้น',hasSnapshot?fmt(e.missing_both):'—','ผล Snapshot R95 ไม่ใช่ยอดรับรอง');
 tile('ไม่พบเวลาเข้า / ไม่พบเวลาออก',hasSnapshot?fmt(e.missing_in)+' / '+fmt(e.missing_out):'—','ผล Snapshot R95 · อาจเปลี่ยนเมื่อมีข้อมูลใหม่');
 tile('วันที่มีผล Snapshot',fmt(e.checked_days),'อัปเดตล่าสุด '+thaiTime(e.latest_check)+(e.stale_days?' · เกิน 3 ชม. '+fmt(e.stale_days)+' วัน':''),e.stale_days?'warn':'');
 tile('CSV ไม่พบรหัสใน Master',fmt(c.unmatched_codes)+' รหัส',fmt(c.unmatched_rows)+' แถว · พบใน Master ปัจจุบัน '+fmt(c.unmatched_codes_now_in_master)+' รหัส','warn');
 tile('CSV ทิศทางขัดแย้ง',fmt(c.conflict_events)+' เหตุการณ์',fmt(c.conflict_rows)+' แถว · IN และ OUT เวลาเดียวกัน '+fmt(c.conflict_both_modes)+' เหตุการณ์','warn');
 tile('หลักฐานตรงเวลาในกลุ่มขัดแย้ง',fmt(c.conflict_exact_email)+' / '+fmt(c.conflict_exact_log),'TextTime / Time Logs · ไม่ใช้เดาทิศทาง');
 tile('CSV ที่ระบบป้องกันไว้',fmt(c.protected_rows),'ไม่ฝืนแก้ข้อมูลที่รับรอง รอบปิด หรือมีเงื่อนไขป้องกัน');
 tile('GF Pending เข้าเกณฑ์กู้คืน',fmt(p.eligible),'แยกจาก '+fmt(p.outside_auto_scope)+' รายการที่ไม่เข้าเกณฑ์แก้ไขอัตโนมัติ',p.eligible?'warn':'good');
 tile('Recovery Cron',j.active&&j.r97_configured?'R97 เปิดใช้งาน':'ต้องตรวจสอบ','รอบล่าสุด '+thaiTime(j.started_at)+' · '+(statusName[j.status]||j.status||'—'),j.active&&j.r97_configured?'good':'warn');
 tile('Snapshot Cron R95',v.active?'เปิดใช้งาน':'ต้องตรวจสอบ','รอบล่าสุด '+thaiTime(v.started_at)+' · '+(statusName[v.status]||v.status||'—'),v.active?'good':'warn');
 add('p',panel,'Snapshot เป็นผลประเมิน ณ เวลาที่ตรวจแต่ละวัน ไม่ใช่ผลสดหรือผลรับรอง · CSV ที่พักเป็นหลักฐานเดิมสำหรับตรวจต้นทาง ไม่ต้องนำเข้าซ้ำทั้งไฟล์','note');
}
async function downloadReviewR98(button,start,end){
 const key=authorizedKey(),g=generation;if(!key||!active()||$('start').value!==start||$('end').value!==end)return;
 button.disabled=true;const ac=new AbortController(),timer=setTimeout(()=>ac.abort(),30000);
 try{
  let req=app().state.client.rpc('ta_get_csv_attendance_review_r98',{p_start_date:start,p_end_date:end});
  if(typeof req.abortSignal==='function')req=req.abortSignal(ac.signal);
  const {data,error}=await req;
  if(g!==generation||key!==authorizedKey()||!active()||$('start').value!==start||$('end').value!==end)return;
  if(error||data?.status!=='REVIEW_ONLY'||!Array.isArray(data.rows))throw Error('CSV review read failed');
  if(data.truncated){notify('รายการเกินขีดจำกัด กรุณาเลือกช่วงวันที่สั้นลงก่อนส่งออก',true);return;}
  if(data.rows.length!==Number(data.total))throw Error('CSV count mismatch');
  // Quote CSV fields and protect against spreadsheet formula interpretation.
  const field=x=>{let v=String(x??'');if(/^[\s]*[=+\-@]/.test(v))v="'"+v;return '"'+v.replace(/"/g,'""')+'"';};
  const columns=['รหัสพนักงาน','วันที่ลงเวลา','เวลาลงเวลา','ทิศทางใน CSV','จำนวนแถวต้นทาง','สถานะพักตรวจ','พบรหัสใน Master ปัจจุบัน','พบเวลาเดียวกันใน TextTime','พบเวลาเดียวกันใน Time Logs'];
  const rows=data.rows.map(r=>[r.emp_code,r.punch_date,r.punch_time,r.modes,r.source_rows,r.status,r.master_match_now?'พบ':'ไม่พบ',r.exact_email?'พบ':'ไม่พบ',r.exact_log?'พบ':'ไม่พบ']);
  const csv='\uFEFF'+[columns,...rows].map(r=>r.map(field).join(',')).join('\r\n');
  const url=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'})),a=document.createElement('a');a.href=url;a.download='TimeClock_CSV_Review_'+start+'_'+end+'.csv';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
  notify('ส่งออกรายการที่ต้องตรวจ '+fmt(rows.length)+' เหตุการณ์ (อ่านอย่างเดียว)',false);
 }catch(_){if(g===generation&&key===authorizedKey()&&active())notify('ไม่สามารถส่งออกรายการตรวจ CSV ได้ กรุณาลองใหม่',true);}
 finally{clearTimeout(timer);if(g===generation&&key===authorizedKey()&&active())button.disabled=false;}
}
function renderAssurance(result){
 const root=$('completeness'),panel=add('div',root,undefined,'r89-progress');panel.id='r91-assurance';root.insertBefore(panel,root.children[1]||null);
 const head=add('div',panel,undefined,'r89-progress-head'),left=add('div',head);add('strong',left,'R91 · ตรวจสอบความครบถ้วนแบบอิสระ');add('div',left,'เทียบ Employee Master, TextTime, CSV, Attendance และผลจาก Detail View','muted');
 const state=add('strong',head,'ยังไม่รับรองทั้งระบบ','r89-state warn');state.id='r91-state';
 if(!result||result.error||!result.data){add('p',panel,result?.message||'ยังไม่มีผลตรวจ R91 ในช่วงวันที่เลือก หรือไม่สามารถอ่านผลตรวจได้','note');return;}
 const d=result.data,a=d.attendance||{},sc=d.scan||{},src=d.source_calendar_day||{};
 const scanned=Number(sc.scanned_days),requested=Number(sc.requested_days);
 add('p',panel,thaiDate(d.start_date)+' – '+thaiDate(d.end_date)+' · ตรวจแล้ว '+fmt(scanned)+' / '+fmt(requested)+' วัน · ข้อมูลเก่าสุด '+thaiTime(sc.oldest_scan)+' · ตรวจล่าสุด '+thaiTime(sc.newest_scan)+(Number(sc.stale_days)>0?' · มี '+fmt(sc.stale_days)+' วันเกิน 24 ชั่วโมง':'')+(d.auto_scan_active?' · เปิดตรวจอัตโนมัติ':' · ยังไม่ได้เปิดตรวจอัตโนมัติ'),'note');
 if(result.clipped)add('p',panel,'ตรวจเฉพาะวันที่ตั้งแต่ 1 ธ.ค. 2569 ถึงวันปัจจุบันลบ 2 วัน เพื่อหลีกเลี่ยงกะข้ามวันและไฟล์ที่ยังมาไม่ครบ','note');
 if(!scanned){add('p',panel,'ยังไม่มี Snapshot ในช่วงนี้ ไม่สามารถสรุปว่าตกหล่นเป็นศูนย์','note');return;}
 const grid=add('div',panel,undefined,'r89-checkgrid');
 function tile(label,value,detail,warn=false){const t=add('div',grid,undefined,'r89-check'),l=add('div',t);add('strong',l,label);add('div',l,detail,'note');add('span',t,value==null?'—':fmt(value),'r89-check-value '+(warn&&Number(value)>0?'warn':''));}
 tile('พนักงาน-วันตาม Master',a.master_employee_days,'ขอบเขตเบื้องต้นจากวันเริ่มงานและวันพ้นสภาพ ยังไม่ใช่ขอบเขตที่รับรองแล้ว');
 tile('ไม่มีทั้ง Attendance และ Calculation',a.master_no_rows,'รวมทุกบริบท รวมวันหยุดและผู้ที่ยังต้องตรวจสอบ Scope',true);
 tile('ไม่มีแถว แต่มีสัญญาณต้นทางวันเดียวกัน',a.master_no_rows_source_signal,'ยังต้องจับคู่กะ ไม่ใช่ยอดตกหล่นที่ยืนยันแล้ว',true);
 tile('ไม่มีแถว แต่มี Work Pattern',a.master_no_rows_explicit_pattern,'ต้องตรวจการสร้างบริบทวันทำงาน',true);
 tile('มีแถวเพียงตารางเดียว',a.master_one_row_missing,'Attendance หรือ Calculation ขาดอีกตาราง',true);
 tile('Worker ผ่าน แต่ยังพบสัญญาณเวลาที่ไม่ถูกจับคู่',a.processed_window_review,'ตรวจซ้ำโดยอิสระจากสถานะ PROCESSED',true);
 tile('สัญญาณเวลาเข้าหรือออกในช่วง ±3 ชม.',a.window_review,'ยังต้องยืนยันการจับคู่ตามกะและความเป็นเจ้าของเวลา',true);
 tile('พบสัญญาณทั้งสองด้าน',a.both_window_review,'กลุ่มย่อยของสัญญาณในช่วงจับเวลา ไม่ใช่คู่ที่ยืนยันแล้ว',true);
 tile('วันหยุดที่พบสัญญาณต้นทาง',a.nonworkday_source_review,'ตรวจเฉพาะบริบทวันหยุดที่มี Calculation แล้ว',true);
 tile('ฐานข้อมูลเทียบ Detail View ไม่ตรง',a.stored_view_mismatch,'ตรวจแถวที่มีอยู่และเวลาแสดงผลจาก View ไม่ใช่ Browser UAT',true);
 tile('Email · เวลาไม่ซ้ำในต้นทาง',src.email_distinct_punches,'ตามวันปฏิทินที่ลงเวลา');
 tile('Email · ไม่พบเวลาเดียวกันใน time_logs',src.email_no_exact_log_time,'อาจเป็นการปัดเศษหรือเวลาไม่ถูกเลือกตามกะ ยังไม่ถือว่าตกหล่น',true);
 tile('CSV · เวลาไม่ซ้ำใน time_logs',src.csv_distinct_logged_punches,'ตามวันปฏิทินที่ลงเวลา');
 tile('CSV R90A · Batch จริงที่เสร็จ',d.csv_r90_finished_batches,'ทุกช่วงวันที่ ไม่ใช่ผลทดสอบ Rollback');
 const wrap=add('div',panel);wrap.style.overflowX='auto';wrap.style.maxWidth='100%';const table=add('table',wrap);table.style.minWidth='780px';const th=add('thead',table),tr=add('tr',th);['วันที่','ตรวจล่าสุด','Master','ไม่มีทั้ง 2 แถว','ไม่มีแถว + มีสัญญาณ','Worker ผ่าน + สัญญาณค้าง','View ไม่ตรง'].forEach(v=>add('th',tr,v));const tb=add('tbody',table);
 for(const x of (d.daily||[])){const y=x.attendance;row(tb,[thaiDate(x.work_date),x.checked_at?thaiTime(x.checked_at):'ยังไม่ตรวจ',...(y?['master_employee_days','master_no_rows','master_no_rows_source_signal','processed_window_review','stored_view_mismatch'].map(k=>fmt(y[k])):['—','—','—','—','—'])]);}
 add('p',panel,'เกณฑ์รับรอง: ต้องยืนยัน Scope ทุกพนักงาน-วัน, ความครบถ้วนของต้นทาง, ผลการจับคู่และการคำนวณ, และทดสอบหน้าเว็บจริงทั้ง Email/CSV ก่อนแสดงว่าผ่านทั้งระบบ ตัวเลขกลุ่มย่อยอาจซ้อนกัน ห้ามนำมาบวกเป็นยอดตกหล่น','note');
}
async function loadAssurance(s,e,ac){
 const cutoff=isoDay(new Date(Date.parse(bkkToday()+'T00:00:00Z')-2*86400000));const start=s<'2026-12-01'?'2026-12-01':s;const end=e>cutoff?cutoff:e;
 if(start>end)return {message:'ช่วงวันที่เลือกยังอยู่นอกขอบเขต R91 (ตั้งแต่ 1 ธ.ค. 2569 ถึงวันปัจจุบันลบ 2 วัน)'};
 try{let req=app().state.client.rpc('ta_get_attendance_assurance_r91',{p_start_date:start,p_end_date:end});if(typeof req.abortSignal==='function')req=req.abortSignal(ac.signal);const {data,error}=await req;if(error||data?.version!=='R91A'||!data.scan||!data.attendance)throw Error('R91 assurance unavailable');return {data,clipped:start!==s||end!==e};}catch(err){return {error:true,message:'อ่านผล R91 ไม่สำเร็จ · ไม่สามารถยืนยันความครบถ้วนได้'};}
}
function markCompletenessStale(){if(!hasData)return;const e=document.getElementById('r89-state');if(e){e.className='r89-state warn';text(e,'ข้อมูลครั้งก่อน · ยังไม่ได้ยืนยันสถานะล่าสุด')}const r91=document.getElementById('r91-state');if(r91)text(r91,'ข้อมูลครั้งก่อน · ยังไม่ยืนยันล่าสุด')}
function render(data){const s=data.summary||{},h=data.health||{},ds=Array.isArray(data.daily)?data.daily:[],ready=Array.isArray(data.r86_ready)?data.r86_ready:[],holds=Array.isArray(data.r86_holds)?data.r86_holds:[];
chip('recovery',h.recovery_enabled?'● Auto Recovery เปิดใช้งาน':'● Auto Recovery หยุด',h.recovery_enabled);chip('worker',h.gi_enabled&&h.gf_enabled?'● GI / GF เปิดใช้งาน':'● Worker ไม่พร้อม',h.gi_enabled&&h.gf_enabled);chip('cron',h.cron_active&&h.last_cron_run?.status==='succeeded'?'● Cron รอบล่าสุดสำเร็จ':h.cron_active?'● Cron เปิดใช้งาน':'● Cron หยุด',h.cron_active&&h.last_cron_run?.status==='succeeded');text($('asof'),(data.start_date && data.end_date ? thaiDate(data.start_date)+' – '+thaiDate(data.end_date)+' · ' : '')+(data.scan_from&&data.scan_from!==data.as_of?'ตรวจระหว่าง '+thaiTime(data.scan_from)+' – '+thaiTime(data.as_of):'ข้อมูล ณ '+thaiTime(data.as_of))+' น.');
renderCompleteness(data);
const queueTotal=ready.reduce((a,x)=>a+Number(x.n||0),0);const cards=[['มี TextTime ในช่วงจับเวลา รอตรวจสอบ',s.window_review,'สัญญาณที่ยังไม่จับคู่ ไม่ใช่ยอดตกหล่นที่ยืนยันแล้ว','warn'],['กู้คืนผ่าน Postcheck',s.recovered_verified,'พนักงาน-วันไม่ซ้ำ จากชุด Audit ที่ติดตาม','good'],['เข้าเกณฑ์ R86 เบื้องต้น',queueTotal,'รายการที่พร้อมเข้าสู่ Preview',''],['รอ Postcheck',s.pending_postcheck,'ตรวจสอบความถูกต้องหลังบันทึก','warn'],['Attendance ว่างทั้งสองด้าน',s.blank_both,'รวมทุกบริบท เช่น วันหยุดและวันลา',''],['Attendance ขาดด้านเดียว',s.partial,'พบเวลาเข้า หรือเวลาออกเพียงด้านเดียว',''],['ต้องรักษาข้อมูลเดิม',s.protected_raw,'มีสัญญาณ TextTime แต่ติดเงื่อนไขรับรอง/รอบ/ลา',''],['Postcheck ไม่ผ่าน',s.postcheck_failed,'รายการที่ต้องตรวจสอบทันที',Number(s.postcheck_failed)>0?'bad':'good']];const kp=clear('kpis');cards.forEach(([label,v,hint,cls])=>{const c=add('article',kp,undefined,'card');add('div',c,label,'k');add('div',c,fmt(v),'v '+cls);add('div',c,hint,'hint')});
const hp=clear('health');kv(hp,'Cron ล่าสุด',statusName[h.last_cron_run?.status]||h.last_cron_run?.status||'ยังไม่พบ');kv(hp,'Cron เวลาเริ่มล่าสุด',thaiTime(h.last_cron_run?.started_at));kv(hp,'Cron Recovery ปัจจุบัน',data.triage?.recovery_job?.r97_configured?'R97':'ตรวจสอบ');kv(hp,'Cron Snapshot R95 ล่าสุด',thaiTime(data.triage?.evaluation_job?.started_at));kv(hp,'Worker GI ล่าสุด',thaiTime(h.gi_last_tick_at));kv(hp,'สถานะ Worker GI',h.gi_last_status||'—');kv(hp,'จำนวนที่ Worker ทำวันนี้ / จำกัด',fmt(h.gi_daily_handled)+' / '+fmt(h.gi_daily_limit));kv(hp,'TextTime ที่ยังไม่เสร็จ',fmt(h.import_pending),h.import_pending?'warn':'good');kv(hp,'กู้คืนยืนยันล่าสุด',thaiTime(h.last_verified_at));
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
function wipe(){stop();hideR153();hasData=false;$("content").hidden=true;for(const id of ["completeness","kpis","health","queue","bars","daily","lanes","holds"])clear(id);for(const id of ["recovery","worker","cron","asof"])text($(id),"");notify("กรุณาเข้าสู่ระบบด้วย HR Admin",false)}
function sync(){const key=authorizedKey();if(key!==sessionKey){wipe();sessionKey=key;}setNav(!!key);if(!key&&app()?.state?.currentPage===PAGE){app()?.switchPage?.("dashboard");}}
async function load(){
 const key=authorizedKey();if(!key||!active()||busy)return;
 const s=$("start").value,e=$("end").value,n=(Date.parse(e)-Date.parse(s))/86400000;
 if(!s||!e||s<'2026-11-01'||e>lastPastDay()||n<0||n>30){notify("กรุณาเลือกช่วงย้อนหลังไม่เกิน 31 วัน ตั้งแต่ 1 พ.ย. 2569 และไม่รวมวันนี้",true);return;}
 const g=++generation;busy=true;
 for(const id of ["refresh","current","previous","start","end"])$(id).disabled=true;
 // Stop dashboard-only evaluation before starting Monitor; no overlapping new read requests.
 document.dispatchEvent(new Event('timeclock:recovery-loading-r301'));
 markCompletenessStale();notify("กำลังอ่านข้อมูลล่าสุดจาก Production…",false);
 const ac=new AbortController();controller=ac;const timeout=setTimeout(()=>ac.abort(),180000);
 const isCurrent=()=>g===generation&&key===authorizedKey()&&active();
 let baseReady=false,baseError=false;
 r153Message("กำลังตรวจข้อมูลต้นทางและผล Attendance ล่าสุด…");
 try{
   // Load the fast operational monitor first; its result remains independent of R153.
   try{
     const data=await loadR98R302(s,e,ac,key,g);if(!isCurrent())return;
     if(data?.version!=="R98"||!data.summary||!data.completeness||!data.csv_intake||!data.triage)throw Error("Unexpected response");
     render(data);baseReady=true;
     const assurance=await loadAssurance(s,e,ac);if(!isCurrent())return;
     renderAssurance(assurance);renderTriage(data);
     notify("โหลด Monitor แล้ว · กำลังตรวจความคืบหน้า R153…",false);
   }catch(err){
     if(!isCurrent())return;
     if(["42501","PGRST301","PGRST302"].includes(String(err?.code))){hasData=false;$("content").hidden=true;hideR153();notify("เซสชันหมดอายุหรือไม่มีสิทธิ์ HR Admin กรุณาเข้าสู่ระบบใหม่",true);return;}
     baseError=true;markCompletenessStale();
     notify("ไม่สามารถโหลด Monitor ล่าสุดได้"+(hasData?" · แสดงข้อมูลครั้งก่อน":"")+" · กำลังตรวจ R153 แยกต่างหาก",true);
   }
   if(ac.signal.aborted)throw Error("Monitor timed out");
   try{
     const report=await loadR153(s,e,ac,key,g);if(!isCurrent())return;renderR153(report);
     if(baseReady&&!baseError)$("notice").hidden=true;
     else notify("ตรวจ R153 ล่าสุดสำเร็จ · ข้อมูล Monitor ส่วนอื่นยังอ่านไม่สำเร็จ กรุณารีเฟรชอีกครั้ง",true);
   }catch(err){
     if(!isCurrent())return;
     r153Message("ไม่สามารถอ่านผล R153 ล่าสุดได้ กรุณารีเฟรชใหม่ · ไม่ใช้ข้อมูลครั้งก่อนยืนยันว่าครบ");
     notify(baseReady?"Monitor โหลดแล้ว แต่ยังตรวจความคืบหน้า R153 ไม่ครบ":"ไม่สามารถอ่านผลล่าสุดครบทุกส่วน กรุณารีเฟรชอีกครั้ง",true);
   }
 }catch(err){
   if(!isCurrent())return;
   r153Message("ยังตรวจความคืบหน้า R153 ไม่ครบ · ไม่ใช้ข้อมูลครั้งก่อนยืนยันว่าครบ");
   notify(ac.signal.aborted?"การอ่านข้อมูลเกินเวลาที่กำหนด กรุณาลองรีเฟรชอีกครั้ง":"ไม่สามารถโหลดข้อมูลล่าสุดได้",true);
 }finally{
   clearTimeout(timeout);if(g===generation){controller=null;busy=false;for(const id of ["refresh","current","previous","start","end"])$(id).disabled=false;}
 }
}
function restartTimer(){clearInterval(timer);timer=null;if($("auto").checked&&active()&&authorizedKey())timer=setInterval(()=>{if(document.visibilityState==="visible"&&active())load()},300000)}
function activate(){sync();if(!authorizedKey()||!active())return;$("start").max=$("end").max=lastPastDay();if(!$("start").value||!$("end").value)chooseMonth(false);restartTimer();load()}
function deactivate(){stop();for(const id of ["refresh","current","previous","start","end"])$(id).disabled=false;}
function init(){ $("start").max=$("end").max=lastPastDay();chooseMonth(false);$("current").addEventListener("click",()=>{chooseMonth(false);load()});$("previous").addEventListener("click",()=>{chooseMonth(true);load()});$("refresh").addEventListener("click",load);$("auto").addEventListener("change",restartTimer);sync();}
window.TimeClockAttendanceRecoveryR88={activate,deactivate,sync,load,isAuthorized:()=>!!authorizedKey()};
document.addEventListener("timeclock:profile-ready",sync);document.addEventListener("timeclock:effective-role-changed",sync);window.addEventListener("ta:session-ready",sync);window.addEventListener("timeclock:auth-refreshed",sync);window.addEventListener("timeclock:auth-signed-out",()=>{sessionKey="";wipe();setNav(false);});document.addEventListener("visibilitychange",()=>{if(document.visibilityState==="visible")sync()});if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",init,{once:true});else init();

})();
