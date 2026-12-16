/* R101: small, isolated view-only enhancements. No data access, no credential reads. */
(()=>{
  "use strict";
  const byId=id=>document.getElementById(id);
  const page=byId("page-attendance"), scroll=byId("r101AttScroll"), pin=byId("r101PinStatus");
  if(page&&scroll&&pin){
    const updateWidth=()=>{page.dataset.r101Wide=String(scroll.clientWidth>=850);};
    const toggle=value=>{page.dataset.r101Pinned=String(value);pin.setAttribute("aria-pressed",String(value));pin.textContent=value?"ตรึงสถานะ: เปิด":"ตรึงสถานะ: ปิด";};
    pin.addEventListener("click",()=>toggle(pin.getAttribute("aria-pressed")!=="true"));
    toggle(true);updateWidth();
    if(typeof ResizeObserver==="function")new ResizeObserver(updateWidth).observe(scroll);
    else window.addEventListener("resize",updateWidth);
    // The existing grid creates its KPI labels dynamically. Only change the label, not its count.
    const panel=page.querySelector(".attendance-table-panel-v61462");
    if(panel){
      let pending=false;
      const label=()=>{pending=false;const elem=byId("attGridMissing")?.parentElement?.querySelector("span");if(elem&&elem.textContent==="รูดบัตรไม่ครบ")elem.textContent="ไม่พบเวลาเข้า/ออก";};
      label();
      new MutationObserver(()=>{if(!pending){pending=true;requestAnimationFrame(label);}}).observe(panel,{childList:true,subtree:true});
    }
  }
  const input=byId("portalLoginPin"),button=byId("r101RevealPin");
  if(input&&button){
    const set=value=>{input.type=value?"text":"password";button.setAttribute("aria-pressed",String(value));button.textContent=value?"ซ่อน PIN":"แสดง PIN";};
    set(false);
    button.addEventListener("click",()=>set(input.type==="password"));
    input.form?.addEventListener("submit",()=>set(false),true);
    document.addEventListener("visibilitychange",()=>{if(document.hidden)set(false);});
    document.querySelectorAll("[data-auth-tab]").forEach(tab=>tab.addEventListener("click",()=>set(false)));
  }
})();