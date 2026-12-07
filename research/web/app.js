"use strict";
const byId = id => document.getElementById(id);
const panes = ["home", "events", "affect", "life", "settings"];
const titles = ["状态总览", "交互时间线", "情绪与人格", "生活手记", "对话接口"];
const moodNames = {relaxed:"舒展",exuberant:"雀跃",docile:"温顺",dependent:"依恋",bored:"沉闷",anxious:"不安",hostile:"愠怒",disdainful:"冷淡"};
const emotionNames = {liking:"喜爱",joy:"喜悦",hope:"期待",surprise:"惊讶",relief:"释然",satisfaction:"满足",dependency:"依赖",anger:"生气",irritation:"烦躁",disappointment:"失落",fear:"害怕",drowsiness:"困意",welcome:"重逢的欢喜"};
const clips = {meal_rice:"开电饭煲吃饭",look_around:"四下张望",idle_stretch:"伸懒腰",click_happy:"开心摇晃",startled:"吓一跳",hum:"哼歌",stroll_walk:"侧身慢走",stroll_run:"小跑",float_step:"游动",run_in_place:"奔跑",idle:"待机",head_pat:"摸头",nap:"打盹",poke:"轻戳",tail:"摆尾",dragging:"被拖动",dragging_release:"放手",eat_token:"吃点心",dependency:"抱手摇尾",angry:"叉腰嘟嘴",sleepy:"闭眼揉眼",yawn:"打哈欠",welcome:"伸手迎接",blanket_sleep:"盖被入睡"};
const activityNames = {dreaming:"做梦",exploring:"东张西望",resting:"歇一会儿",anticipating:"惦记下一件小事"};
const decisionSources = {model:"模型",local:"本地规则",fallback:"模型不可用，使用本地规则"};
let page = "home", revision = 0, busy = false;
let selectedDay = "", referenceID = "", visibleCount = 30;
let diaryListKey = "", decisionKey = "", lifeRequestPending = false;
const listKeys = new Map();
function el(tag, text, cls) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (cls) node.className = cls;
  return node;
}
function navigate(to) {
  page = to;
  revision++;

  panes.forEach((id,i) => {
    byId(id).hidden = id !== to;
    document.querySelector('[data-page="'+id+'"]').setAttribute("aria-current", id === to ? "page" : "false");
    if(id === to) byId("heading").textContent = titles[i];
  });
  if(to === "settings") loadSettings();
  refresh();
}
document.querySelectorAll("[data-page],[data-to]").forEach(b => b.onclick = () => navigate(b.dataset.page || b.dataset.to));
function changeFilter() {
  referenceID = "";
  visibleCount = 30;
  revision++;
  refresh();
}
byId("query").oninput = changeFilter;
byId("withThought").onchange = changeFilter;
byId("momentDay").onchange = () => { selectedDay = byId("momentDay").value; changeFilter(); };
byId("moreMoments").onclick = () => { visibleCount += 30; revision++; refresh(); };
byId("clearRef").onclick = changeFilter;
function showToday() {
  selectedDay = "";
  referenceID = "";
  visibleCount = 30;
  byId("query").value = "";
  byId("withThought").checked = false;
  navigate("events");
}
byId("allBehaviors").onclick = showToday;
byId("homeTimeline").onclick = showToday;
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
function momentTime(timestamp, zone) {
  if(!timestamp) return null;
  const time = el("time",new Date(timestamp).toLocaleTimeString("zh-CN",{
    timeZone:zone, hour:"2-digit", minute:"2-digit", second:"2-digit", hour12:false
  }),"moment-time");
  time.dateTime = timestamp;
  return time;
}
function strength(value) {
  if(value == null || value === "") return "";
  const n = Number(value);
  return Number.isFinite(n) && n >= 0 && n <= 1 ? String(Number(n.toFixed(3))) : "";
}
function signedScore(value) {
  if(typeof value !== "number" && (typeof value !== "string" || !value.trim())) return null;
  const n = Number(value);
  return Number.isFinite(n) && Math.abs(n) <= 1 ? Number(n.toFixed(3)) : null;
}
function signedText(n) {
  if(n === 0) return "0";
  return (n < 0 ? "−" : "+") + Math.abs(n).toFixed(3);
}
function polarity(n) {
  return n < 0 ? "负面" : n > 0 ? "正面" : "中性";
}
function showGauge(host,value) {
  const n = signedScore(value);
  if(host.dataset.score === String(n)) return;
  host.dataset.score = String(n);
  if(n === null) { host.replaceChildren(el("p","暂无心情分值","note")); return; }
  const readout = el("div",undefined,"valence-readout");
  readout.append(el("b",signedText(n)),el("span",polarity(n)));
  const track = el("div",undefined,"valence-track");
  track.setAttribute("role","meter");
  for(const [key,value] of Object.entries({label:"总体心情",valuemin:-1,valuemax:1,valuenow:n,valuetext:polarity(n)+" "+signedText(n)})) {
    track.setAttribute("aria-"+key,String(value));
  }
  for(const value of [Math.max(0,-n), Math.max(0,n)]) {
    const half = el("progress");
    half.max=1; half.value=value; half.setAttribute("aria-hidden","true");
    track.append(half);
  }
  const labels = el("div",undefined,"valence-labels");
  labels.setAttribute("aria-hidden","true");
  for(const label of ["−1 负面","0 中性","+1 正面"]) labels.append(el("span",label));
  host.replaceChildren(readout,track,labels);
}
function valenceChange(before, after) {
  const start = signedScore(before), end = signedScore(after);
  if(end === null) return "";
  return (start === null ? "" : signedText(start)+" → ") + signedText(end)+"　"+polarity(end);
}
function fact(list, label, value, className) {
  if(!value) return;
  list.append(el("dt",label),el("dd",value,className));
}
function momentCard(m, zone, selected = false) {
  const card = el("article",undefined,"moment");
  if(m.id) card.dataset.id = m.id;
  if(selected) card.classList.add("selected-moment");
  const time = momentTime(m.timestamp,zone);
  if(time) card.append(time);
  const content = el("div",undefined,"moment-content");
  const heading = el("div",undefined,"moment-heading");
  heading.append(el("h3",m.title,"moment-title"));
  const mood = moodNames[m.mood] || m.mood;
  if(mood) heading.append(el("span","心境 · "+mood,"mood-pill"));
  content.append(heading);
  const facts = el("dl",undefined,"moment-facts");
  fact(facts,m.behaviorLabel || "行为",m.behavior,"moment-behavior");
  fact(facts,"总体心情",valenceChange(m.valenceBefore,m.valenceAfter),"moment-valence");
  const feeling = emotionNames[m.emotion] || m.emotion;
  if(feeling) {
    const before = strength(m.before), after = strength(m.after);
    const levels = before && after ? before+" → "+after : after;
    fact(facts,"短期情绪",feeling+(levels?"　强度 "+levels:""),"moment-feeling");
  }
  if(m.thought) {
    fact(facts,"想法",m.thought,"moment-thought");
    const source = decisionSources[m.source] || m.source;
    const later = m.thoughtTimestamp && m.thoughtTimestamp !== m.timestamp;
    const at = later ? new Date(m.thoughtTimestamp).toLocaleString("zh-CN",{
      timeZone:zone,month:"long",day:"numeric",hour:"2-digit",minute:"2-digit",hour12:false
    }) : "";
    const attribution = [at,source].filter(Boolean).join(" · ");
    if(attribution) facts.lastElementChild.append(el("small",attribution,"thought-source"));
  }
  fact(facts,"回看时的心情",valenceChange(m.reviewValenceBefore,m.reviewValenceAfter),"moment-valence");
  if(m.reviewEmotion || m.reviewMood) {
    const name = emotionNames[m.reviewEmotion] || m.reviewEmotion;
    const before = strength(m.reviewBefore), after = strength(m.reviewAfter);
    const levels = before && after ? before+" → "+after : after;
    const mood = moodNames[m.reviewMood] || m.reviewMood;
    fact(facts,"回看时的情绪",[name,levels && "强度 "+levels,mood && "心境 · "+mood].filter(Boolean).join("　"),"moment-feeling");
  }
  fact(facts,"说的话",m.speech,"moment-speech");
  content.append(facts);
  card.append(content);
  return card;
}
function drawMoments(id, moments, zone, emptyText) {
  const key = JSON.stringify([moments,zone,emptyText,id === "rows" ? referenceID : ""]);
  if(listKeys.get(id) === key) return;
  listKeys.set(id,key);
  const cards = moments.map(m => momentCard(m,zone,id === "rows" && !!referenceID));
  byId(id).replaceChildren(...(cards.length ? cards : [el("p",emptyText,"empty")]));
}
function renderRecentThought(data) {
  let latest, latestTime = -Infinity;
  for(const moment of data.moments) {
    if(!moment.thought) continue;
    const time = Date.parse(moment.thoughtTimestamp || moment.timestamp);
    if(time > latestTime) { latest = moment; latestTime = time; }
  }
  const box = byId("homeThought");
  box.hidden = !latest;
  byId("homePad").hidden = !!latest;
  if(!latest) return;
  box.querySelector("p").textContent = latest.thought;
  const at = new Date(latestTime).toLocaleString("zh-CN",{timeZone:data.timeZone,
    month:"long",day:"numeric",hour:"2-digit",minute:"2-digit",hour12:false});
  const source = decisionSources[latest.source] || latest.source;
  box.querySelector("small").textContent = [latest.thoughtTimestamp ? at : "片段时间 "+at,source].filter(Boolean).join(" · ");
}
function momentsPath() {
  if(page !== "events") return "api/moments";
  const params = new URLSearchParams();
  if(referenceID) params.set("ref",referenceID);
  else {
    if(selectedDay) params.set("day",selectedDay);
    if(byId("query").value.trim()) params.set("q",byId("query").value.trim());
  }
  return "api/moments?"+params;
}
function renderTimeline(data) {
  if(referenceID) selectedDay = data.day;
  const days = [...new Set([...(data.days || []),data.day].filter(Boolean))].sort().reverse();
  const dayField = byId("momentDay");
  const key = JSON.stringify([days,selectedDay,selectedDay ? "" : data.day]);
  if(dayField.dataset.key !== key) {
    const today = el("option",selectedDay ? "今天" : "今天 · "+data.day);
    today.value = "";
    const options = days.map(day => {
      const opt = el("option",day); opt.value = day; return opt;
    });
    dayField.replaceChildren(today,...options);
    dayField.value = selectedDay;
    dayField.dataset.key = key;
  }
  byId("dayCSV").href = "events.csv?day="+encodeURIComponent(data.day);
  byId("dayJSON").href = "events.json?day="+encodeURIComponent(data.day);
  let moments = data.moments;
  if(referenceID) moments = moments.filter(m => m.id === referenceID || m.sourceIDs?.includes(referenceID));
  if(byId("withThought").checked) moments = moments.filter(m => !!m.thought);
  const notice = byId("refNotice");
  notice.hidden = !referenceID;
  notice.firstElementChild.textContent = moments.length ? "已定位到来源片段。" : "这条来源没有对应的生活片段。";
  byId("nrows").textContent = data.day+" · "+moments.length+" 个片段";
  const visible = moments.slice(0,visibleCount);
  let empty = "当天还没有生活片段。";
  if(byId("query").value.trim()) empty = "没有找到匹配的生活片段。";
  else if(byId("withThought").checked) empty = "这一天还没有留下想法的片段。";
  else if(referenceID) empty = "可查看当天全部片段，或下载原始记录。";
  drawMoments("rows",visible,data.timeZone,empty);
  byId("moreMoments").hidden = visible.length >= moments.length;
}
async function refresh() {
  if(busy) return;
  busy=true;
  const version=revision;
  try{
    const showMoments = ["home","events","life"].includes(page);
    const [s,data,entries]=await Promise.all([api("api/status"),showMoments?api(momentsPath()):null,page==="life"?api("api/diaries"):[]]);
    if(version!==revision) return;
    byId("error").textContent="";
    byId("connection").textContent=s.failed?"记录中断":({off:"未开启试记",active:"正在记录",paused:"已暂停",ended:"试记已结束"}[s.mode]);
    byId("pose").textContent=(s.visible?(clips[s.clip]||s.clip):"已收起")+" · "+(s.roaming?"全屏漫游":"漫游已暂停");
    byId("mood").textContent=byId("mood2").textContent=s.mood?"心境 · "+(moodNames[s.mood]||s.mood):"";
    document.querySelectorAll(".valence-gauge").forEach(host=>showGauge(host,s.valence));
    document.querySelectorAll(".pad").forEach(box=>box.replaceChildren(...["愉悦度 P","唤醒度 A","支配度 D"].map((l,i)=>meter(l,s.pad[i],-1,1))));
    const mapping=(names,map)=>Object.entries(map).map(([key,clip])=>names[key]+" · "+(clips[clip]||clip)).join("　");
    byId("expressionMap").textContent="短期情绪　"+mapping(emotionNames,s.emotionClips);
    byId("moodMap").textContent="平静时按心境　"+mapping(moodNames,s.moodClips);
    if(page==="life") renderLife(s,data,entries);
    const active=Object.entries(s.emotions).sort((a,b)=>b[1]-a[1]);
    byId("emotionlist").replaceChildren(...(active.length?active.map(([k,v])=>meter(emotionNames[k]||k,v,0,1)):[el("p","当前没有活跃的短期情绪。","empty")]));
    byId("bio").textContent=s.description;byId("version").textContent="角色卡版本 "+s.revision;
    byId("human").textContent=["touch","drag","feed","sleep","sleepBubblePopped","playStarted","riceMoved"].reduce((n,k)=>n+(s.counts[k]||0),0);
    byId("trips").textContent=s.counts.walkStarted||0;
    if(page==="home") {
      byId("total").textContent = data.moments.length;
      renderRecentThought(data);
      drawMoments("recent",data.moments.slice(0,4),data.timeZone,"今天还没有生活片段。");
    }
    if(page==="events") renderTimeline(data);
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
function renderLife(s,data,entries){
  const clock=t=>t?new Date(t*1000).toLocaleTimeString("zh-CN",{hour12:false}):"待定";
  const decision = s.lifeDecision || {};
  byId("lifeState").textContent = s.lifeBusy ? "大肥鱼正在想下一步……" : (decision.activity ? "" : s.lifeActivity || "等待第一次生活决定");
  const currentKey=JSON.stringify(decision);
  if(currentKey!==decisionKey) {
    decisionKey=currentKey;
    const current = byId("currentDecision");
    current.replaceChildren();
    if(decision.activity) {
      current.append(momentCard({
        title:activityNames[decision.activity] || decision.activity, behavior:decision.action,
        behaviorLabel:decision.presentation === "已在桌面绘制动作首帧" ? "行为" : "想做的事", thought:decision.thought,
        mood:decision.mood, emotion:decision.emotion, before:decision.prior_strength,
        after:decision.active_strength, source:decision.source,
        valenceBefore:decision.valence_before,valenceAfter:decision.valence_after
      },data.timeZone));
      const details = el("details",undefined,"decision-details");
      const facts = el("dl",undefined,"moment-facts");
      fact(facts,"近期互动",decision.influences);
      if(decision.round_mood) fact(facts,"陪玩结束时",moodNames[decision.round_mood] || decision.round_mood);
      const roundValence = signedScore(decision.round_valence);
      if(roundValence !== null) fact(facts,"结束时的总体心情",signedText(roundValence)+"　"+polarity(roundValence));
      if(decision.round_joy != null) fact(facts,"结束时的喜悦强度",strength(decision.round_joy));
      const caughtBefore = strength(decision.catch_joy_before), caughtAfter = strength(decision.catch_joy_after);
      if(caughtBefore && caughtAfter) fact(facts,"追到饭碗时的喜悦强度",caughtBefore+" → "+caughtAfter);
      if(decision.reference_event) {
        const link = el("button","查看这一局陪玩","link"); link.onclick = () => openEvent(decision.reference_event);
        const ref = el("dd"); ref.append(link); facts.append(el("dt","来源"),ref);
      }
      if(facts.children.length) {
        details.append(el("summary","相关互动"),facts); current.append(details);
      }
    }
  }
  byId("lifeClock").textContent="下一次生活节拍　"+clock(s.nextTick);
  byId("runLife").disabled=lifeRequestPending || s.lifeBusy;
  byId("reviewPlay").disabled=lifeRequestPending || s.lifeBusy || s.mode!=="active" || s.failed;
  byId("enableLife").disabled=lifeRequestPending || s.lifeRemoteEnabled;
  byId("disableLife").disabled=lifeRequestPending || !s.lifeRemoteEnabled;
  const notes=[s.lifeRemoteEnabled?"已启用模型生活节拍":"当前使用本地生活节拍"];
  if(s.mode!=="active" || s.failed) notes.push("开启并保持本地试记后，新节拍会写入两处日志。");
  if(s.lifeNote) notes.push(s.lifeNote);
  byId("lifeNote").textContent=notes.join(" · ");
  byId("writeDiary").disabled=s.diaryBusy || !s.diaryDestination || s.mode!=="active";
  byId("disableDiary").disabled=!s.diaryDestination;
  byId("enableDiary").disabled=s.mode!=="active";
  if(s.diaryNote) byId("diaryFeedback").textContent=s.diaryNote;
  const key=JSON.stringify(entries);
  if(key!==diaryListKey){
    diaryListKey=key;
    const box=byId("diaryEntries");box.replaceChildren();
    if(!entries.length)box.append(el("p","还没有日记。","empty"));
    for(const d of entries){
      const item=el("details",undefined,"entry");
      item.append(el("summary","第 "+d.day+" 天 · AI 生成 · "+d.model+" · v"+d.revision));
      d.lines.forEach((line,i)=>{
        const p=el("p",line+" ");
        const ref=el("button","来源动作","link");ref.onclick=()=>openEvent(d.sources[i]);
        p.append(ref);item.append(p);
      });
      item.ontoggle=()=>{if(item.open) providerRequest("api/diary/open",{day:d.day,revision:d.revision}).catch(()=>{});};
      box.append(item);
    }
  }
  drawMoments("behaviors",data.moments.slice(0,12),data.timeZone,"今天还没有生活片段。");
}
function openEvent(id) {
  referenceID=id;
  byId("query").value="";
  byId("withThought").checked=false;
  visibleCount=30;
  navigate("events");
}
const lifeActions=[["enableLife","enable"],["disableLife","disable"],["runLife","tick"],["reviewPlay","play-review"]];
for(const [button,action] of lifeActions){
  byId(button).onclick=async()=>{
    if(lifeRequestPending)return;
    lifeRequestPending=true;
    for(const [id] of lifeActions) byId(id).disabled=true;
    try {
      if(action==="enable"){
        const c=await api("api/settings");
        const host=new URL(c.base).host;
        if(!confirm("允许 "+host+" 的 "+c.model+" 处理生活节拍？\n\n"+byId("lifeDisclosure").textContent))return;
      }
      const result=await providerRequest("api/life/"+action,{});
      byId("lifeFeedback").textContent=result.message;
    }catch(e){byId("lifeFeedback").textContent=e.message;}
    finally{lifeRequestPending=false;revision++;refresh();}
  };
}
for(const [button,action] of [["enableDiary","enable"],["disableDiary","disable"],["writeDiary","write"]]){
  byId(button).onclick=async()=>{
    try{
      if(action==="enable"){
        const c=await api("api/settings");
        if(!confirm("允许把今后记录的当天动作摘要及大肥鱼人设发给 "+new URL(c.base).host+" 的 "+c.model+" 写第一人称日记？日记保存在本机。"))return;
      }
      const result=await providerRequest("api/diary/"+action,{});
      byId("diaryFeedback").textContent=result.message;refresh();
    }catch(e){byId("diaryFeedback").textContent=e.message;}
  };
}

const initialPane = location.hash.slice(1);
if(panes.includes(initialPane)) navigate(initialPane); else refresh();
setInterval(() => { if(!document.hidden) refresh(); },2500);
