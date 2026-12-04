"use strict";
const byId = id => document.getElementById(id);
const panes = ["home", "events", "affect", "settings"];
const titles = ["状态总览", "交互时间线", "情绪与人格", "对话接口"];
const moodNames = {relaxed:"舒展",exuberant:"雀跃",docile:"温顺",dependent:"依恋",bored:"沉闷",anxious:"不安",hostile:"烦躁",disdainful:"冷淡"};
const emotionNames = {liking:"喜爱",joy:"喜悦",hope:"期待",surprise:"惊讶",relief:"释然",satisfaction:"满足"};
const clips = {stroll_walk:"侧身慢走",stroll_run:"小跑",float_step:"游动",run_in_place:"奔跑",idle:"待机",head_pat:"摸头",nap:"打盹",poke:"轻戳",tail:"摆尾",dragging:"被拖动",dragging_release:"放手",eat_token:"吃点心"};
const actors = {participant:"参与者",pet:"大肥鱼",system:"系统"};
let page = "home", revision = 0, lastList = "", busy = false;
function el(tag, text, cls) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (cls) node.className = cls;
  return node;
}
function navigate(to) {
  page = to;
  revision++;
  lastList = "";
  panes.forEach((id,i) => {
    byId(id).hidden = id !== to;
    document.querySelector('[data-page="'+id+'"]').setAttribute("aria-current", id === to ? "page" : "false");
    if(id === to) byId("heading").textContent = titles[i];
  });
  if(to === "settings") loadSettings();
  refresh();
}
document.querySelectorAll("[data-page],[data-to]").forEach(b => b.onclick = () => navigate(b.dataset.page || b.dataset.to));
byId("query").oninput = () => { revision++; refresh(); };
byId("date").textContent = new Intl.DateTimeFormat("zh-CN",{dateStyle:"full"}).format(new Date());
function meter(label, value, min, max) {
  const row = el("div",undefined,"meter");
  const m = el("progress");
  m.max=max-min; m.value=value-min; m.setAttribute("aria-valuetext",value.toFixed(2)); m.setAttribute("aria-label",label);
  row.append(el("span",label),m,el("b",value.toFixed(2)));
  return row;
}
async function api(url) {
  const response = await fetch(url,{cache:"no-store"});
  if(!response.ok) throw Error("读取失败");
  return response.json();
}
function renderList(rows, labels) {
  const list = page === "events" ? byId("rows") : byId("recent");
  if(page === "home") rows=rows.slice(0,6);
  const key=JSON.stringify(rows.map(r=>r.event_id))+page;
  if(lastList===key) return;
  lastList=key;
  const openIds=new Set([...list.querySelectorAll("details[open]")].map(n=>n.dataset.id));
  list.replaceChildren();
  byId("nrows").textContent = "最新匹配 · "+rows.length+" / 300";
  if(!rows.length) list.append(el("p", page==="events"&&byId("query").value?"没有匹配的记录。":"暂无交互记录。可以从菜单栏「鲸」开启本地试记。","empty"));
  for(const r of rows) {
    const t=el("time",new Date(r.timestamp).toLocaleTimeString("zh-CN",{hour12:false}));
    const name=el("span",labels[r.event_type] || r.event_type), actor=el("span",actors[r.initiator]||r.initiator,"actor");
    if(page==="home") {const line=el("div",undefined,"mini");line.append(t,name,actor);list.append(line);continue;}
    const entry=el("details",undefined,"entry"), summary=el("summary");
    entry.dataset.id=r.event_id;entry.open=openIds.has(r.event_id);
    summary.append(t,name,actor);
    let payload=r.event_payload;try{payload=JSON.parse(payload);}catch{}
    entry.append(summary,el("pre",JSON.stringify({...r,event_payload:payload},null,2)));
    if(r.parent_event_id){const button=el("button","查看触发事件","link");button.onclick=()=>{byId("query").value=r.parent_event_id;revision++;refresh();};entry.append(button);}
    list.append(entry);
  }
}
async function refresh() {
  if(busy) return;
  busy=true;
  const version=revision;
  try{
    const [s,rows]=await Promise.all([api("api/status"),["settings","affect"].includes(page)?[]:api("api/events?q="+encodeURIComponent(page==="events"?byId("query").value:""))]);
    if(version!==revision) return;
    byId("error").textContent="";
    byId("connection").textContent=s.failed?"记录中断":({off:"未开启试记",active:"正在记录",paused:"已暂停",ended:"试记已结束"}[s.mode]);
    byId("pose").textContent=(s.visible?(clips[s.clip]||s.clip):"已收起")+" · "+(s.roaming?"全屏漫游":"漫游已暂停");
    byId("mood").textContent=byId("mood2").textContent=moodNames[s.mood]||s.mood;
    document.querySelectorAll(".pad").forEach(box=>box.replaceChildren(...["愉悦度 P","唤醒度 A","支配度 D"].map((l,i)=>meter(l,s.pad[i],-1,1))));
    const active=Object.entries(s.emotions).sort((a,b)=>b[1]-a[1]);
    byId("emotionlist").replaceChildren(...(active.length?active.map(([k,v])=>meter(emotionNames[k]||k,v,0,1)):[el("p","当前没有活跃的短期情绪。","empty")]));
    byId("bio").textContent=s.description;byId("version").textContent="角色卡版本 "+s.revision;
    byId("human").textContent=["touch","drag","feed","sleep"].reduce((n,k)=>n+(s.counts[k]||0),0);
    byId("trips").textContent=s.counts.walkStarted||0;
    byId("total").textContent=Object.values(s.counts).reduce((a,b)=>a+b,0);
    if(page==="home" || page==="events") renderList(rows,s.labels);
  }catch{byId("connection").textContent="已断开";byId("error").textContent="连接中断。请从大肥鱼菜单重新打开后台。";}
  finally{busy=false;if(version!==revision) refresh();}
}
let providerBusy = false;
function setHost(){
  try{byId("providerHost").textContent=new URL(byId("providerBase").value).host || "所填服务";}catch{byId("providerHost").textContent="所填服务";}
}
byId("providerBase").oninput=()=>{setHost();byId("allowChat").checked=false;};
function showConfig(c){
  byId("providerBase").value=c.base;byId("providerModel").value=c.model;byId("providerStyle").value=c.instruction;
  byId("allowChat").checked=c.enabled;byId("logChat").checked=c.metadata;byId("providerKey").value="";
  byId("providerKey").placeholder=c.hasKey?"已保存，留空可沿用":"输入密钥";
  byId("keyState").textContent=c.hasKey?"密钥已存入本机钥匙串。":"密钥将保存在本机钥匙串。";
  byId("testProvider").disabled=!c.enabled || !c.hasKey;
  setHost();
}
async function providerRequest(path,payload){
  const response=await fetch(path,payload===undefined?{cache:"no-store"}:{method:"POST",cache:"no-store",
    headers:{"Content-Type":"application/json","X-Fish-Console":"settings"},body:JSON.stringify(payload)});
  const result=await response.json();
  if(!response.ok) throw Error(result.message || "操作失败。");
  return result;
}
async function loadSettings(){
  if(providerBusy)return;
  providerBusy=true;byId("providerFields").disabled=true;
  try{showConfig(await providerRequest("api/settings"));byId("providerFields").disabled=false;byId("providerNote").textContent="";}
  catch(e){byId("providerNote").textContent=e.message;}
  finally{providerBusy=false;}
}
async function changeSettings(path,payload,success){
  if(providerBusy)return;
  providerBusy=true;byId("providerFields").disabled=true;byId("providerNote").textContent="处理中…";
  try{
    const data=await providerRequest(path,payload);
    if("base" in data) showConfig(data);
    byId("providerNote").textContent=data.message || success;
  }catch(e){byId("providerNote").textContent=e.message;}
  finally{providerBusy=false;byId("providerFields").disabled=false;}
}
byId("providerForm").onsubmit=e=>{
  e.preventDefault();
  changeSettings("api/settings",{base:byId("providerBase").value.trim(),model:byId("providerModel").value.trim(),
    instruction:byId("providerStyle").value,key:byId("providerKey").value,enabled:byId("allowChat").checked,metadata:byId("logChat").checked},"已保存。右键大肥鱼，选择「和大肥鱼聊天」。");
};
byId("testProvider").onclick=()=>changeSettings("api/settings/test",{},"");
byId("removeProvider").onclick=()=>{
  if(confirm("移除本机保存的接口设置和密钥，并清空当前对话？")) changeSettings("api/settings/remove",{},"已移除。");
};
if(location.hash==="#settings") navigate("settings");else refresh();
setInterval(()=>{if(!document.hidden) refresh();},2500);
