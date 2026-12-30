/* R301: cancel stale dashboard evaluation, two-day sequential requests, no overlap with Monitor. */
/* R190: bounded dashboard requests and timeout-only subdivision; retains R96 read-only/scoped contract.
   R96: read-only, scoped, preliminary attendance evaluation for the dashboard.
   Never changes the original attendance totals, payroll or certification.
   Loads sequentially after the original dashboard request has settled. */
(()=>{
  'use strict';
  const byId=id=>document.getElementById(id);
  const app=()=>window.TimeClockApp?.state;
  const filters=new Set(['dashStart','dashEnd','dashSide','dashDivision','dashZone','dashDepartment']);
  const isoDate=/^\d{4}-\d{2}-\d{2}$/;
  const format=n=>Number(n).toLocaleString('th-TH');
  let generation=0, rows=[], context=null, controller=null;
  const add=(date,days)=>{const d=new Date(date+'T00:00:00Z');d.setUTCDate(d.getUTCDate()+days);return d.toISOString().slice(0,10);};
  const today=()=>{const parts=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Bangkok',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());const v=t=>parts.find(p=>p.type===t)?.value;return [v('year'),v('month'),v('day')].join('-');};
  function make(tag,text,cls){const el=document.createElement(tag);if(cls)el.className=cls;if(text!=null)el.textContent=text;return el;}
  function mount(){
    const main=byId('dashboardExecutiveKpisV616FD');if(!main)return null;
    if(byId('dashboardEvaluationR96'))return byId('dashboardEvaluationR96');
    const section=make('section',null,'dashboard-executive-kpi-v616fd');
    section.id='dashboardEvaluationR96';section.hidden=true;
    section.style.cssText='margin:12px 0;padding:14px;display:none';
    const top=make('div');top.style.cssText='display:flex;align-items:center;gap:8px;flex-wrap:wrap';
    top.append(make('strong','ผลประเมินล่าสุดจาก TextTime (เบื้องต้น)'));
    const refresh=make('button','ตรวจอีกครั้ง','btn');refresh.type='button';refresh.id='dashboardEvaluationRefreshR96';refresh.addEventListener('click',start);
    const exportBtn=make('button','CSV','btn');exportBtn.type='button';exportBtn.id='dashboardEvaluationExportR96';exportBtn.disabled=true;exportBtn.addEventListener('click',download);
    top.append(refresh,exportBtn);section.append(top);
    const status=make('div','');status.id='dashboardEvaluationStatusR96';status.setAttribute('role','status');status.style.cssText='font-size:12px;line-height:1.5;margin:6px 0';
    const cards=make('div');cards.id='dashboardEvaluationCardsR96';cards.style.cssText='display:grid;grid-template-columns:repeat(auto-fit,minmax(135px,1fr));gap:8px';
    const note=make('p','ส่วนนี้แสดงผลตรวจเบื้องต้นแยกจากยอดหลักด้านบน ไม่ใช่ยอดรับรองเวลา','r101-eval-note');
    section.append(note,status,cards);main.insertAdjacentElement('afterend',section);return section;
  }
  function clear(){
    generation++;controller?.abort();controller=null;rows=[];context=null;
    const section=byId('dashboardEvaluationR96');if(section){section.hidden=true;section.style.display='none';}
    byId('dashboardEvaluationCardsR96')?.replaceChildren();const b=byId('dashboardEvaluationExportR96');if(b)b.disabled=true;
  }
  function current(c,id){
    const s=app();return id===generation&&s?.currentPage==='dashboard'&&s.user?.id===c.user&&s.client===c.client&&s.managerDashboardV616EQ===c.payload;
  }
  function show(message,values){
    const status=byId('dashboardEvaluationStatusR96'),cards=byId('dashboardEvaluationCardsR96');if(!status||!cards)return;
    status.textContent=message;cards.replaceChildren();
    if(values)for(const [label,n] of [['ขาดงาน (ไม่พบทั้งเข้า–ออก)',values.missing_both],['ไม่พบเวลาเข้า',values.missing_in],['ไม่พบเวลาออก',values.missing_out]]){
      const item=make('div',null,'dashboard-executive-kpi-v616fd');item.style.cssText='min-width:0;padding:10px';
      item.append(make('small',label),make('div',format(n)+' รายการ','dashboard-executive-kpi-value-v616fd'));cards.append(item);
    }
  }
  async function start(){
    const s=app(),payload=s?.managerDashboardV616EQ,key=payload?._filterKeyV616EQ;
    if(!s?.client||!s.user?.id||s.currentPage!=='dashboard'||!key||s.dashboardLoadingR1)return;
    clear();const section=mount();if(!section)return;
    const parts=key.split('|');if(parts.length!==6||!isoDate.test(parts[0])||!isoDate.test(parts[1]))return;
    const [start,end,side,division,zone,org]=parts;
    if(end<'2026-12-01')return;
    const from=start<'2026-12-01'?'2026-12-01':start,to=end<add(today(),-1)?end:add(today(),-1);
    section.hidden=false;section.style.display='block';
    if(to<from){show('ยังไม่มีวันทำงานที่ถึงกำหนดตรวจข้อมูล');return;}
    if(to>add(from,30)){show('เลือกช่วงตรวจผลไม่เกิน 31 วัน แล้วโหลด Dashboard อีกครั้ง');return;}
    const ac=new AbortController();controller=ac;
    const c={payload,user:s.user.id,client:s.client,from,to,key},id=++generation;context=c;
    const button=byId('dashboardEvaluationRefreshR96');button.disabled=true;
    show('กำลังตรวจผลจาก TextTime ตามสิทธิ์และตัวกรองที่เลือก…');
    const collected=[];
    // R190: seven-day requests exceeded PostgreSQL's statement timeout at full HR scope.
    // R301: start at two days, split only confirmed timeouts, and never publish incomplete totals.
    const days=(a,b)=>Math.round((Date.parse(b)-Date.parse(a))/86400000)+1;
    let checked=0;
    async function readRange(d,last){
      if(!current(c,id))throw new Error('STALE_REQUEST');
      let request=c.client.rpc('ta_get_dashboard_latest_evaluation_r96',{p_start_date:d,p_end_date:last,p_side_id:side||null,p_division_id:division||null,p_zone:zone||null,p_org_id:org||null});
      if(typeof request.abortSignal==='function')request=request.abortSignal(ac.signal);
      const {data,error}=await request;
      if(!current(c,id))throw new Error('STALE_REQUEST');
      if(error){
        if(error.code==='57014'){
          if(d===last)throw new Error('QUERY_TIMEOUT');
          const middle=add(d,Math.floor((days(d,last)-1)/2));
          await readRange(d,middle);
          await readRange(add(middle,1),last);
          return;
        }
        if(error.code==='42501'||error.code==='PGRST301')throw new Error('ACCESS_REQUIRED');
        throw new Error('READ_FAILED');
      }
      if(!data||data.provisional!==true)throw new Error('INVALID_RESULT');
      if(data.status==='WAIT_IMPORT')throw new Error('WAIT_IMPORT');
      if(data.status==='BASELINE_CHANGED')throw new Error('BASELINE_CHANGED');
      if(!['READY','WAIT_EXPORT_OR_CLOSED'].includes(data.status))throw new Error('CHECK_WITHHELD');
      if(!Array.isArray(data.daily)||data.daily.length!==Number(data.verified_days))throw new Error('INVALID_RESULT');
      for(const r of data.daily){
        if(!isoDate.test(r.work_date)||r.work_date<d||r.work_date>last||['missing_both','missing_in','missing_out'].some(k=>!Number.isSafeInteger(Number(r[k]))||Number(r[k])<0))throw new Error('INVALID_RESULT');
        collected.push({work_date:r.work_date,missing_both:Number(r.missing_both),missing_in:Number(r.missing_in),missing_out:Number(r.missing_out)});
      }
      checked+=days(d,last);
      show('กำลังตรวจผลจาก TextTime: '+checked+' / '+days(from,to)+' วันตามตัวกรองที่เลือก…');
    }
    try{
      for(let d=from;d<=to;d=add(d,2)){
        if(!current(c,id))return;
        await readRange(d,add(d,1)<to?add(d,1):to);
      }
      if(!current(c,id))return;
      if(new Set(collected.map(r=>r.work_date)).size!==collected.length)throw new Error('INVALID_RESULT');
      rows=collected.sort((a,b)=>a.work_date.localeCompare(b.work_date));
      if(!rows.length){show('ยังไม่มีวันที่ผ่านเกณฑ์ตรวจเบื้องต้น หรือรอบระบบปิดแล้ว');return;}
      const sums=rows.reduce((a,r)=>({missing_both:a.missing_both+r.missing_both,missing_in:a.missing_in+r.missing_in,missing_out:a.missing_out+r.missing_out}),{missing_both:0,missing_in:0,missing_out:0});
      show('ตรวจได้ '+rows.length+' วัน จาก '+(Math.round((Date.parse(to)-Date.parse(from))/86400000)+1)+' วันที่ถึงกำหนด · แยกจากยอดหลักและผลรับรอง · อาจเปลี่ยนเมื่อได้รับข้อมูลใหม่',sums);
      byId('dashboardEvaluationExportR96').disabled=false;
    }catch(e){
      if(current(c,id)){
        rows=[];
        const messages={QUERY_TIMEOUT:'ตรวจผลใช้เวลาเกินกำหนด แม้ตรวจทีละวันแล้ว กรุณาลดช่วงวันที่หรือลองใหม่',WAIT_IMPORT:'กำลังรับข้อมูลต้นทาง กรุณาตรวจอีกครั้งหลังประมวลผลไฟล์',BASELINE_CHANGED:'ระบบระงับผลตรวจเบื้องต้นเนื่องจากมีการเปลี่ยนแปลงเงื่อนไขตรวจสอบ',ACCESS_REQUIRED:'ไม่สามารถตรวจผลได้ด้วยสิทธิ์ปัจจุบัน กรุณาตรวจสอบการเข้าสู่ระบบ',INVALID_RESULT:'ผลตรวจไม่ครบหรือไม่ตรงตามรูปแบบ ระบบจึงไม่แสดงยอด'};
        show(messages[e?.message]||'ยังตรวจผลเบื้องต้นไม่สำเร็จ กรุณาตรวจอีกครั้ง');
      }
    }finally{
      if(current(c,id))button.disabled=false;
      if(controller===ac)controller=null;
    }
  }
  function download(){
    const c=context;if(!c||!rows.length||!current(c,generation))return;
    const csv='\uFEFFวันที่,ขาดงานเบื้องต้น (ไม่พบทั้งเข้าออก),ไม่พบเวลาเข้าเบื้องต้น,ไม่พบเวลาออกเบื้องต้น,สถานะ\r\n'+rows.map(r=>[r.work_date,r.missing_both,r.missing_in,r.missing_out,'PRELIMINARY'].join(',')).join('\r\n');
    const u=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'}));const a=make('a');a.href=u;a.download='Attendance_Evaluation_'+c.from+'_'+c.to+'.csv';a.click();setTimeout(()=>URL.revokeObjectURL(u),1000);
  }
  document.addEventListener('change',e=>{if(filters.has(e.target?.id))clear();});
  document.addEventListener('click',e=>{if(e.target?.closest?.('#loadDashboardBtn,[data-go-page],[data-logout]'))clear();});
  document.addEventListener('timeclock:recovery-loading-r301',clear);
  window.addEventListener('timeclock:auth-signed-out',clear);
  document.addEventListener('timeclock:dashboard-load-settled-r1',()=>{void start();});
})();