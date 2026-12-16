/* R102. Read-only scoped dashboard indicators. Uses values already returned by current RPC. */
(()=>{
  "use strict";
  const byId=id=>document.getElementById(id);
  const note=byId("r102DashboardDateNote"), start=byId("dashStart"),end=byId("dashEnd"),quick=byId("r102DashThroughYesterday"),load=byId("loadDashboardBtn"),host=byId("dashboardWorkforceAreaChartV616EQ");
  if(!note||!start||!end||!quick||!load||!host)return;
  const iso=/^\d{4}-\d{2}-\d{2}$/;
  const bangkokToday=()=>{const p=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Bangkok",year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(new Date());const v=k=>p.find(x=>x.type===k)?.value;return [v("year"),v("month"),v("day")].join("-");};
  const previousDay=date=>{const d=new Date(date+"T00:00:00Z");d.setUTCDate(d.getUTCDate()-1);return d.toISOString().slice(0,10);};
  const payload=()=>window.TimeClockApp?.state?.managerDashboardV616EQ;
  function reconcileDates(){
    const today=bangkokToday(),yesterday=previousDay(today);
    const key=payload()?._filterKeyV616EQ;
    const [from,to]=typeof key==="string"?key.split("|"):[];
    quick.hidden=!(iso.test(start.value)&&start.value<=yesterday&&iso.test(end.value)&&end.value>=today);
    quick.disabled=load.disabled;
    const text=iso.test(from||"")&&iso.test(to||"")&&from<=today&&to>=today?
      "ผลชุดนี้รวมวันนี้ ซึ่งบางกะอาจยังไม่สิ้นสุดหรือยังได้รับข้อมูลไม่ครบ ควรใช้ช่วงถึงเมื่อวานเมื่อต้องการเทียบวันย้อนหลัง (ยังขึ้นกับความพร้อมของข้อมูล)": "";
    note.hidden=!text;
    if(note.textContent!==text)note.textContent=text;
  }
  quick.addEventListener("click",()=>{
    const date=previousDay(bangkokToday());
    if(load.disabled||!iso.test(start.value)||start.value>date||end.value<=date)return;
    end.value=date;end.dispatchEvent(new Event("change",{bubbles:true}));
    load.click();reconcileDates();
  });
  function renderUnclassified(){
    const source=payload()?.workforce;
    if(!Array.isArray(source))return;
    const summary=host.querySelector(".dashboard-workforce-note-v616eq");
    if(summary?.textContent.includes("รอกำหนดรูปแบบ"))summary.textContent=summary.textContent.replace("รอกำหนดรูปแบบ","รอกำหนดประเภท");
    const rows=[...host.querySelectorAll(".dashboard-workforce-row-v616eq")];
    const requested=["กรุงเทพฯ","ตจว."].map(area=>source.find(r=>r?.area===area));
    const max=Math.max(1,...requested.map(r=>Number(r?.total||0)));
    rows.forEach(row=>{
      const area=row.querySelector(".dashboard-workforce-label-v616eq strong")?.textContent;
      const r=requested.find(x=>x?.area===area);
      if(!r)return;
      const counts=[r.total,r.car,r.motorcycle,r.support,r.unclassified].map(Number);
      if(counts.some(n=>!Number.isSafeInteger(n)||n<0))return;
      const [total,car,moto,support,unknown]=counts;
      if(car+moto+support+unknown!==total)return;
      const track=row.querySelector(".dashboard-workforce-track-v616eq"),countsBox=row.querySelector(".dashboard-workforce-counts-v616eq");
      if(!track||!countsBox||row.querySelector(".r102-unclassified"))return;
      const number=n=>n.toLocaleString("th-TH");
      if(unknown>0){const cell=document.createElement("i");cell.className="r102-unclassified";cell.style.width=(unknown/max*100)+"%";cell.tabIndex=0;cell.setAttribute("role","img");cell.setAttribute("aria-label","รอกำหนดประเภท "+number(unknown)+" คน");cell.dataset.chartTipV616ez=encodeURIComponent(JSON.stringify({title:"รอกำหนดประเภท",date:area,value:number(unknown)+" คน",counts:"ช่างเทคนิคทั้งหมด "+number(total)+" คน",note:"สัดส่วน "+(total?(unknown/total*100).toFixed(1):"0.0")+"%",color:"#8191a3"}));track.append(cell);}
      const label=document.createElement("span");label.className="r102-unclassified";label.append("รอกำหนดประเภท ");const b=document.createElement("b");b.textContent=number(unknown);label.append(b);countsBox.append(label);
    });
  }
  function sync(){reconcileDates();renderUnclassified();}
  document.addEventListener("timeclock:dashboard-rendered-v616h",sync);
  document.addEventListener("timeclock:dashboard-load-settled-r1",sync);
  [start,end].forEach(el=>el.addEventListener("change",reconcileDates));
  const mo=new MutationObserver(sync);mo.observe(host,{childList:true,subtree:true});mo.observe(load,{attributes:true,attributeFilter:["disabled"]});
  const context=byId("dashboardContextRangeV616DW");if(context)mo.observe(context,{childList:true,subtree:true});
  sync();
})();