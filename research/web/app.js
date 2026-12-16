"use strict";
const byId = id => document.getElementById(id);
const panes = ["home", "events", "affect", "life", "settings"];
const titles = ["状态总览", "交互时间线", "情绪与人格", "生活手记", "对话接口"];
const moodNames = {relaxed:"舒展",exuberant:"雀跃",docile:"温顺",dependent:"依恋",bored:"沉闷",anxious:"不安",hostile:"愠怒",disdainful:"冷淡"};
const emotionNames = {liking:"喜爱",joy:"喜悦",hope:"期待",surprise:"惊讶",relief:"释然",satisfaction:"满足",dependency:"依赖",anger:"生气",irritation:"烦躁",disappointment:"失落",fear:"害怕",drowsiness:"困意",welcome:"重逢的欢喜"};
const presenceNames = {neutral:"平静",exuberant:"雀跃",dependent:"依恋",relaxed:"舒展",docile:"温顺",hostile:"愠怒",anxious:"不安",disdainful:"冷淡",bored:"沉闷",sleepy:"犯困"};
const clips = {reading:"捧书翻页",gaming:"玩接星星",journaling:"落笔写字",circle_flight:"张开双手转圈飞",dizzy:"晕乎乎地晃了晃",meal_rice:"开电饭煲吃饭",look_around:"四下张望",idle_stretch:"伸懒腰",click_happy:"开心摇晃",startled:"吓一跳",hum:"哼歌",stroll_walk:"侧身慢走",stroll_run:"小跑",float_step:"游动",run_in_place:"奔跑",idle:"待机",head_pat:"摸头",nap:"打盹",poke:"轻戳",tail:"摆尾",dragging:"被拖动",dragging_release:"放手",eat_token:"吃点心",dependency:"抱手摇尾",angry:"叉腰嘟嘴",sleepy:"闭眼揉眼",yawn:"打哈欠",welcome:"伸手迎接",blanket_sleep:"盖被入睡"};
const activityNames = {dreaming:"做梦",exploring:"东张西望",resting:"歇一会儿",anticipating:"惦记下一件小事"};
const decisionSources = {model:"模型",local:"本地规则",fallback:"模型不可用，使用本地规则"};
let page = "home", revision = 0, busy = false;
let selectedDay = "", referenceID = "", visibleCount = 30;
let diaryListKey = "", decisionKey = "", lifeRequestPending = false;
const listKeys = new Map();
let pilot8=false, pilotActive=false, pilotClosed=false, opened=false, moodShown=false;
function closePilot(){
  if(pilotClosed) return;
  pilotClosed=true;
  pilotActive=false;
  revision++;
  listKeys.clear();
  diaryListKey=decisionKey=referenceID=selectedDay="";
  lastShelf=null;
  document.body.replaceChildren(el("main","本机后台已关闭。请从菜单栏「鲸」核对预试状态，重新进入。"));
  document.body.hidden=false;
}
function foreground(){
  return !document.hidden && !document.body.hidden && document.hasFocus();
}
function reportPilot(){
  if(!pilot8 || pilotClosed || !foreground()) return;
  if(!opened){
    opened=true;
    if(pilotActive) providerRequest("api/pilot/open",{}).catch(closePilot);
  }
  if(moodShown) return;
  const inView=[...document.querySelectorAll(".valence-readout,.mood-pill,.moment-valence")].some(node=>{
    const rect=node.getBoundingClientRect();
    return rect.width>0 && rect.height>0 && rect.top<innerHeight && rect.bottom>0;
  });
  if(inView){
    moodShown=true;
    if(pilotActive) providerRequest("api/pilot/mood",{}).catch(closePilot);
  }
}
function revalidatePilot(){
  if(!pilot8 || pilotClosed) return;
  pilotActive=false;
  document.body.hidden=true;
  revision++;
  if(!document.hidden) refresh();
}
document.addEventListener("visibilitychange",revalidatePilot);
window.addEventListener("pagehide",()=>{if(pilot8 && !pilotClosed)document.body.hidden=true;});
window.addEventListener("pageshow",e=>{if(e.persisted) revalidatePilot();});
for(const event of ["focus","scroll","resize"]) window.addEventListener(event,reportPilot,{passive:true});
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
  const response = await fetch(url,pilot8?{cache:"no-store",signal:AbortSignal.timeout(8000)}:{cache:"no-store"});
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
  fact(facts,"邀玩",m.invitationStatus,"moment-invitation");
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
let privacyPending = false;
function privacyButton(id, excluded) {
  const button=el("button",excluded?"排除片段":"恢复片段","link privacy-button");
  button.disabled=privacyPending;
  button.type="button";
  button.onclick=async () => {
    if(privacyPending) return;
    privacyPending=true;
    const note=byId("privacyFeedback");
    note.textContent="正在保存…";
    document.querySelectorAll(".privacy-button").forEach(b=>b.disabled=true);
    byId("rawExports").inert=true;
    try {
      await providerRequest("api/moments/exclusion",{id,excluded});
      note.textContent=excluded?"已排除，后续下载会略过关联记录。可在「记录与导出」中恢复。":"已恢复。仍受其他排除影响的关联记录将继续隐藏。";
      if(excluded && referenceID) referenceID="";
      listKeys.clear();
      diaryListKey="";
      revision++;
      refresh();
    } catch(e) {
      note.textContent="操作未确认。请先刷新核对排除清单，再下载记录。";
    } finally {
      privacyPending=false;
      document.querySelectorAll(".privacy-button").forEach(b=>b.disabled=false);
    }
  };
  return button;
}
function renderExclusions(items, data, labels) {
  byId("rawExports").inert=privacyPending;
  const target=byId("excludedList");
  const key=JSON.stringify([items,data.timeZone]);
  if(target.dataset.key===key) return;
  target.dataset.key=key;
  byId("excludedCount").textContent="已排除 "+items.length+" 个片段";
  target.replaceChildren(...items.map(item=>{
    const time=new Date(item.timestamp).toLocaleString("zh-CN",{timeZone:data.timeZone,hour12:false});
    const row=el("div",undefined,"bar");
    row.append(el("span",time+" · "+(labels[item.kind]||"生活片段")),privacyButton(item.id,false));
    return row;
  }));
}
function drawMoments(id, moments, zone, emptyText) {
  const key = JSON.stringify([moments,zone,emptyText,id === "rows" ? referenceID : ""]);
  if(listKeys.get(id) === key) return;
  listKeys.set(id,key);
  const cards = moments.map(m => {
    const card=momentCard(m,zone,id === "rows" && !!referenceID);
    if(id==="rows" && m.id) card.querySelector(".moment-heading").append(privacyButton(m.id,true));
    return card;
  });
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
const issueLabels = {
  db_busy:"数据库正忙", db_full:"存储空间不足", db_access:"无法访问记录文件", db_io:"读写异常",
  db_constraint:"事件关联异常", db_corrupt:"记录文件损坏", db_error:"写入异常",
  network:"网络不可达", timeout:"请求超时", limited:"服务限流", provider:"服务暂时不可用",
  unauthorized:"密钥或权限异常", balance:"余额不足", not_found:"接口或模型不存在",
  keychain:"钥匙串未解锁", disabled:"连接未启用", changed:"服务需要重新授权",
  model_missing:"未找到所选模型", request:"请求被拒绝", rejected:"服务拒绝请求",
  empty:"返回内容为空", truncated:"内容被截断", filtered:"内容被过滤", format:"响应无法读取",
  life_format:"生活决定格式不符", diary_format:"日记格式不符", configuration:"请检查配置"
};
function renderHealth(s) {
  const study=s.study||{}, rows=byId("healthRows"), h=s.health||{}, d=s.lifeDecision||{};
  const time=t=>t?new Date(t*1000).toLocaleString("zh-CN",{month:"numeric",day:"numeric",hour:"2-digit",minute:"2-digit",hour12:false}):"";
  const paused=s.mode==="paused"||s.mode==="ended";
  const mode=({off:"未开启试记",active:"正在记录",paused:"已暂停",ended:"试记已结束"})[s.mode];
  const pilotName=study.days===8?"八天预试":"七天预试";
  const badge=study.pilotBuild?pilotName+" · ":"";
  byId("connection").textContent=badge+(s.failed?"记录中断":mode);
  const trial=study.cutoff ? (study.days===14?"两周试记":pilotName)+
    (s.mode==="ended"?" · 已结束":" · 第 "+study.day+" / "+study.days+" 天")+
    " · "+new Date(study.cutoff*1000).toLocaleString("zh-CN",{timeZone:study.zone,hour12:false})+" 截止（"+study.zone+"）"
    : "可从菜单栏「鲸」了解并开启"+(study.pilotBuild?pilotName:"试记");
  byId("studyInfo").textContent=trial;
  const display=(code)=>issueLabels[code] || code || "请查看设置";
  rows.replaceChildren();
  function row(title,state,note,warn=false){
    const cell=el("div");
    cell.append(el("span",title),el("strong",state),el("small",note));
    if(warn) cell.className="attention";
    rows.append(cell);
  }
  function metric(sample) {
    if(!sample) return "";
    return [time(sample.at),sample.http?"HTTP "+sample.http:"",sample.ms+" ms",
      sample.recoveredFrom?"已从「"+display(sample.recoveredFrom)+"」恢复":"",
      sample.code!=="ok" && sample.lastSuccess?"上次成功 "+time(sample.lastSuccess):""].filter(Boolean).join(" · ");
  }
  const status=(sample,placeholder)=>!sample?placeholder:sample.code==="ok"?"上次成功":display(sample.code);
  const bad=sample=>!!sample && sample.code!=="ok";
  row("本机心跳",s.lastPulse?time(s.lastPulse):"等待第一次心跳","清醒时每 30 秒检查");
  row("研究记录",s.failed?"写入中断":s.readFailed?"暂时无法读取":mode,
      s.failed?display(s.logError||"写入异常")+" · 正在等待恢复":s.readFailed?"稍后自动刷新":"仅存于本机",s.failed||s.readFailed);
  const source=({model:"模型决定",local:"本地规则",fallback:"本地接管"})[d.source];
  const active=s.lifeRemoteEnabled && !paused && !s.failed;
  const failed=active && (d.source==="fallback"||bad(h.life));
  row("生活节拍",s.lifeBusy?"请求中":!active?"本地规则":source||"等待模型决定",
      [failed?display(h.life?.code||d.request_result||"未记录错误原因"):"",metric(h.life)].filter(Boolean).join(" · ")||
      (active?"已授权模型":"当前不请求模型"),failed);
  row("角色日记",s.diaryBusy?"正在写作":!s.diaryDestination?"未启用":paused||s.failed?"已停写":s.diaryError?display(s.diaryError):s.diaryDestination==="local-facts"?"本地动作摘记":status(h.diary,"等待可写素材"),
      metric(h.diary)||"仅在授权和试记有效期内写作",!!s.diaryDestination&&!paused&&(!!s.diaryError||bad(h.diary)));
  row("对话请求",status(h.chat,"暂无请求"),metric(h.chat)||"发送对话后更新",bad(h.chat));
  for(const [label,sample] of [["对话自检",h.probeChat],["生活节拍自检",h.probe],["日记自检",h.probeDiary]]) {
    row(label,status(sample,"尚未测试"),metric(sample)||"在「对话接口」中手动测试",bad(sample));
  }
  const problems=rows.querySelectorAll(".attention").length;
  byId("healthSummary").textContent=problems?problems+" 项需留意":source?"最近节拍 · "+source:"查看各项状态";
  byId("healthSummary").classList.toggle("attention",problems>0);
}
function roamingStatus(s) {
  if(s.focus) return s.focus+(s.roamingMode==="return"?" · 正回到下沿":" · 暂停主动打扰");
  if(!s.roaming || s.roamingMode==="paused") return "散步已暂停";
  if(s.roamingMode==="return") return "正往屏幕下沿走";
  if(s.roamingMode==="excursion") {
    const seconds=s.excursionRemainingSeconds;
    if(!(seconds>0)) return "全屏小跑";
    const time=seconds<60?"不到 1 分钟":"约 "+Math.round(seconds/60)+" 分钟";
    return "全屏小跑 · 还剩"+time;
  }
  return s.bottomOnly?"只沿屏幕下沿散步":"日常沿屏幕下沿散步";
}
async function refresh() {
  if(busy || pilotClosed) return;
  busy=true;
  const version=revision;
  try{
    const showMoments = ["home","events","life"].includes(page);
    const [s,data,entries,exclusions]=await Promise.all([
      api("api/status"),showMoments?api(momentsPath()).catch(()=>null):null,
      page==="life"?api("api/diaries").catch(()=>null):[],
      page==="events"?api("api/moments/exclusion").catch(()=>null):[]
    ]);
    if(version!==revision) return;
    if(s.study?.days===8) pilot8=true;
    if(pilot8 && (s.study?.days!==8 || !(s.study.day>=5) || !["active","paused","ended"].includes(s.mode))) return closePilot();
    byId("error").textContent="";
    renderHealth(s);
    if(s.readFailed || (showMoments&&!data) || !entries || !exclusions){
      if(pilot8) return closePilot();
      byId("rawExports").inert=true;
      byId("error").textContent="已连上本机桌宠，暂时无法读取记录。页面会自动重试。";
      return;
    }
    const manner = ["idle","stroll_walk"].includes(s.clip) && presenceNames[s.presence];
    byId("pose").textContent=s.visible?((clips[s.clip]||s.clip)+(manner?" · "+manner:"")):"已收起";
    const remark = s.remarkMinutes ? "至少间隔 "+s.remarkMinutes+" 分钟" : "关闭";
    const invite = s.inviteMinutes ? (s.inviteMinutes*0.75)+"–"+s.inviteMinutes+" 分钟" : "关闭";
    byId("attentionInfo").textContent = [s.focus || "正常陪伴",s.bottomOnly?"已禁止全屏小跑":"允许全屏小跑",
      "自言自语 "+remark,"主动邀玩 "+invite].join(" · ")+"。右键大肥鱼，在「专注与打扰」里调整。";
    byId("roamStatus").textContent=s.visible?roamingStatus(s):"";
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
    byId("trips").textContent=s.counts.stroll||0;
    if(page==="home") {
      byId("total").textContent = data.moments.length;
      renderRecentThought(data);
      drawMoments("recent",data.moments.slice(0,4),data.timeZone,"今天还没有生活片段。");
    }
    if(page==="events") { renderTimeline(data); renderExclusions(exclusions,data,s.labels||{}); }
    if(pilot8){
      pilotActive=s.mode==="active" && !s.failed;
      document.body.hidden=document.hidden;
      requestAnimationFrame(reportPilot);
    }
  }catch{if(pilot8) return closePilot(); byId("connection").textContent="本机后台未连接";byId("error").textContent="与桌宠的本地连接中断。请从大肥鱼菜单重新打开后台。";}
  finally{busy=false;if(version!==revision) refresh();}
}
let providerBusy = false, savedProvider = "";
function setHost(){
  try{byId("providerHost").textContent=new URL(byId("providerBase").value).host || "所填服务";}catch{byId("providerHost").textContent="所填服务";}
}
function syncChatPermission(){
  if(byId("pilotChatOptions").hidden) return;
  byId("pilotChat").disabled=!byId("allowChat").checked;
  if(byId("pilotChat").disabled) byId("pilotChat").checked=false;
}
byId("providerBase").oninput=()=>{
  setHost();
  byId("allowChat").checked=false;
  if(pilot8){
    byId("providerKey").value="";
    byId("providerKey").placeholder="更换服务需重新输入密钥";
    syncChatPermission();
  }
};
byId("allowChat").onchange=syncChatPermission;
function showConfig(c){
  if(typeof c.pilotChat==="boolean"){
    pilot8=true;
    byId("providerHeading").textContent="联网与对话接口";
    byId("pilotChatOptions").hidden=false;
    byId("pilotChatLabel").append(byId("chatDisclosure"));
    byId("pilotChat").checked=c.pilotChat;
  }
  byId("providerBase").value=c.base;byId("providerModel").value=c.model;byId("providerStyle").value=c.instruction;
  byId("allowChat").checked=c.enabled;byId("logChat").checked=c.metadata;byId("providerKey").value="";
  syncChatPermission();
  byId("providerKey").placeholder=c.hasKey?"已保存，留空可沿用":"输入密钥";
  byId("keyState").textContent=c.hasKey?"密钥已存入本机钥匙串。":"密钥将保存在本机钥匙串。";
  savedProvider = new URL(c.base).host+" · "+c.model;
  for(const id of ["testProvider","testChatProvider","testLifeProvider","testDiaryProvider"])
    byId(id).disabled=!c.enabled || !c.hasKey;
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
    instruction:byId("providerStyle").value,key:byId("providerKey").value,enabled:byId("allowChat").checked,metadata:byId("logChat").checked,
    ...(pilot8?{pilotChat:byId("allowChat").checked && byId("pilotChat").checked}:{})},
    pilot8?"已保存。":"已保存。右键大肥鱼，选择「和大肥鱼聊天」。");
};
byId("testProvider").onclick=()=>changeSettings("api/settings/test",{},"");
for(const [name,kind,label] of [["Chat","chat","对话"],["Life","life","生活节拍"],["Diary","diary","日记"]]) {
  byId("test"+name+"Provider").onclick=()=>{
    if(confirm("向已保存的接口 "+savedProvider+" 发送一次模拟"+label+"请求吗？可能产生少量费用。只发送虚构场景，不使用你的日志、对话或角色当前状态。"))
      changeSettings("api/settings/test-"+kind,{},"");
  };
}
byId("removeProvider").onclick=()=>{
  if(confirm("移除本机保存的接口设置和密钥，并清空当前对话？")) changeSettings("api/settings/remove",{},"已移除。");
};
let hobbyBusy=false, lastShelf=null;
function showShelf(h) {
  if (!h) return;
  lastShelf=h;
  byId("hobbyStatus").textContent=h.ready?"可以选一件事":"等她空闲时再试";
  byId("bookPage").textContent=h.page?"第 "+h.page+" / "+h.pages+" 页":"短篇故事 · "+h.pages+" 页";
  byId("passage").textContent=h.passage||"一本只有退潮时才寄得出去的故事书。";
  byId("gameBest").textContent=h.rounds?"最高 "+h.best+" 颗 · 共 "+h.rounds+" 局":"还没开局";
  byId("lastGame").textContent=h.rounds?"上一局接到了 "+h.score+" 颗星。"+(h.score===8?"八颗都接住了！":"还有 "+(8-h.score)+" 颗从手边溜走了。"):"三条跑道，八颗星星。看看她这局能接住几颗。";
  byId("lastNote").textContent=h.notes[0]||"小本子的这一页还是空的。";
  byId("notesHistory").hidden=h.notes.length<2;
  byId("olderNotes").replaceChildren(...h.notes.slice(1).map(x=>el("p",x)));
  byId("toggleKnowledge").textContent=h.knowledgeEnabled?"关闭联网查知识":"允许联网查知识";
  byId("toggleKnowledge").disabled=hobbyBusy;
  byId("lookupNotice").textContent=h.notice||"";
  const article=h.knowledgeEnabled && h.article;
  byId("lookupResult").hidden=!article;
  byId("factText").textContent=article?article.title+"　"+article.text:"";
  const link=byId("factLink");
  link.removeAttribute("href");
  link.textContent=article?article.credit:"";
  if(article) {
    try {
      const url=new URL(article.url);
      if(url.origin==="https://data.gov.hk" && !url.username && !url.password) link.href=url.href;
    } catch {}
  }
  for(const b of document.querySelectorAll("[data-hobby]")) {
    const lookup=b.dataset.hobby==="knowledge";
    b.hidden=lookup && !h.knowledgeEnabled;
    b.disabled=hobbyBusy || !h.ready || (lookup&&h.busy);
  }
}
async function startHobby(action){
  if(hobbyBusy || !lastShelf) return;
  if(action==="knowledge-on" && !confirm(byId("knowledgeConsent").textContent+"\n\n允许联网查资料吗？"))return;
  hobbyBusy=true;
  showShelf(lastShelf);
  try {
    const result=await providerRequest("api/life/"+action,{});
    byId("hobbyFeedback").textContent=result.message;
  } catch(e) { byId("hobbyFeedback").textContent=e.message; }
  finally { hobbyBusy=false;revision++;refresh(); }
}
for(const b of document.querySelectorAll("[data-hobby]"))b.onclick=()=>startHobby(b.dataset.hobby);
byId("toggleKnowledge").onclick=()=>startHobby(lastShelf?.knowledgeEnabled?"knowledge-off":"knowledge-on");

function renderLife(s,data,entries){
  showShelf(s.pastimes);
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
  byId("enableLife").disabled=lifeRequestPending || s.lifeRemoteEnabled || s.failed || ["paused","ended"].includes(s.mode);
  byId("disableLife").disabled=lifeRequestPending || !s.lifeRemoteEnabled;
  const notes=[s.mode==="ended"?"试记已到期，生活节拍在本机运行，已停止自动请求模型。":
    s.mode==="paused"||s.failed?"记录暂停期间，生活节拍仅在本机运行。":
    s.lifeRemoteEnabled?"已启用模型生活节拍":"当前使用本地生活节拍"];
  if(s.mode==="off") notes.push("开启并保持本地试记后，新节拍会写入两处日志。");
  if(s.lifeNote) notes.push(s.lifeNote);
  if(decision.request_result && decision.request_result!=="ok") notes.push("上次节拍 · "+(issueLabels[decision.request_result]||decision.request_result)+(decision.http_status?" · HTTP "+decision.http_status:""));
  byId("lifeNote").textContent=notes.join(" · ");
  byId("writeDiary").disabled=s.diaryBusy || s.failed || !s.diaryDestination || s.mode!=="active";
  byId("disableDiary").disabled=!s.diaryDestination;
  if(pilot8) byId("diaryHint").textContent="本地动作摘记由程序按获准的动作整理。模型写作需单独授权，AI 的叙述可能有误。第 8 天会提前尝试，预试结束后停写。";
  byId("enableDiary").disabled=s.failed || s.mode!=="active";
  if(s.diaryNote) byId("diaryFeedback").textContent=s.diaryNote;
  const key=JSON.stringify(entries);
  if(key!==diaryListKey){
    diaryListKey=key;
    const box=byId("diaryEntries");box.replaceChildren();
    if(!entries.length)box.append(el("p","还没有日记。","empty"));
    for(const d of entries){
      const item=el("details",undefined,"entry");
      const source=d.model==="local-facts"?"本地动作摘记":"AI 生成 · "+d.model;
      item.append(el("summary","第 "+d.day+" 天 · "+source+" · v"+d.revision));
      d.lines.forEach((line,i)=>{
        const p=el("p",line+" ");
        const ref=el("button","来源动作","link");ref.onclick=()=>openEvent(d.sources[i]);
        p.append(ref);item.append(p);
      });
      item.ontoggle=()=>{
        if(!item.open || (pilot8 && (!pilotActive || !foreground() || page!=="life"))) return;
        providerRequest("api/diary/open",{day:d.day,revision:d.revision}).catch(()=>{if(pilot8) closePilot();});
      };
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
