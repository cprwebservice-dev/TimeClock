/* R103: scoped display only; preserves gate, locks and handlers. */
(()=>{
  'use strict';
  const byId=id=>document.getElementById(id);
  const page=byId('page-schedule'),status=byId('scheduleLoadStatus'),team=byId('scheduleTeamWrap'),person=byId('scheduleTableWrap'),note=byId('r103ScheduleTimeNote'),view=byId('scheduleViewSwitch');
  if(!page||!status||!team||!person||!view)return;
  const original='ไม่พบข้อมูลตามเงื่อนไขที่เลือก',waiting='ยังไม่ได้โหลดตารางกะ · เลือกพื้นที่ / หน่วยงาน หรือค้นหาพนักงาน แล้วกดโหลดตารางกะ';
  const sync=()=>{
    const ready=!status.classList.contains('hidden')&&(/HR Admin ต้องเลือกพื้นที่/.test(status.textContent)||/ตัวกรองพร้อมแล้ว.*โหลดตารางกะ/.test(status.textContent));
    page.dataset.r103AwaitScope=String(ready);
    status.classList.toggle('r103-await-scope',ready);
    [team,person].forEach(host=>host.querySelectorAll('td.table-empty').forEach(cell=>{
      const expected=ready?original:waiting;const next=ready?waiting:original;
      if(cell.textContent.trim()===expected)cell.textContent=next;
    }));
    view.querySelectorAll('button[data-schedule-view]').forEach(b=>{
      const pressed=String(b.classList.contains('active'));if(b.getAttribute('aria-pressed')!==pressed)b.setAttribute('aria-pressed',pressed);
    });
    if(note)note.hidden=!view.querySelector('button[data-schedule-view="TIME"].active');
  };
  let queued=false;
  const refresh=()=>{if(!queued){queued=true;requestAnimationFrame(()=>{queued=false;sync()});}};
  const observer=new MutationObserver(refresh);
  observer.observe(status,{childList:true,subtree:true,attributes:true,attributeFilter:['class']});
  [team,person].forEach(h=>observer.observe(h,{childList:true,subtree:true}));
  observer.observe(view,{attributes:true,subtree:true,attributeFilter:['class']});
  sync();
})();