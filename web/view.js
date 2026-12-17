// The standalone builder injects only the prechecked public directory and pages.
const rooms = {ge: "Vake", am: "Arabkir"};
const byId = id => document.getElementById(id);
const views = document.querySelectorAll("[data-view]");
const initial = () => ({mode:"both", hidden:{ge:[],am:[]}, blocked:[], offline:{}, older:false, late:false});
let state = initial();

function element(tag, text, className) {
  const node = document.createElement(tag);
  if (text) node.textContent = text;
  if (className) node.className = className;
  return node;
}

function card({event, origin, copies}) {
  const node = element("article");
  const line = element("div", "", "line");
  const time = new Date(event.created_at * 1000).toISOString().slice(11,16);
  line.append(element("strong", rooms[origin] + " · walks"), element("span", time+" UTC", "meta"));
  node.append(line, element("div", event.content, "note"));
  const sources = element("div", "", "sources");
  sources.append(element("small", copies.length === 2 ? "2 copies" : "1 copy"));
  for (const key of copies) {
    const button = element("button", "Hide in " + rooms[key], key);
    button.addEventListener("click", () => {
      state.hidden[key].push(event.id);
      render();
      byId("undo").focus({preventScroll:true});
    });
    sources.append(button);
  }
  const detail = element("details");
  detail.append(element("summary","Event and sources"),
    element("code","ID  " + event.id),element("code","Author  " + event.pubkey),
    element("code","Served by  " + copies.map(k=>rooms[k]).join(", ")));
  node.append(sources,detail);
  return node;
}

function drawSources() {
  byId("operators").replaceChildren();
  for (const [key, label] of Object.entries(rooms)) {
    const row = element("div","","line operator");
    const title = element("div");
    title.append(element("strong",label),element("span",key==="ge"?"Tbilisi · GE":"Yerevan · AM"));
    const button = element("button",state.offline[key]?"Resume":"Pause");
    button.id = "pause-" + key;
    button.setAttribute("aria-label",button.textContent + " " + label);
    button.setAttribute("aria-pressed",String(!!state.offline[key]));
    button.addEventListener("click", () => {
      state.offline[key] = !state.offline[key];
      byId("result").textContent = "";
      render();
      byId("pause-"+key).focus({preventScroll:true});
    });
    row.append(title,button);
    byId("operators").append(row);
  }
}

function render() {
  for (const button of views) button.setAttribute("aria-pressed",String(button.dataset.view===state.mode));
  const {items,missing} = feed(fixture,state);
  const message = missing.length ? "Incomplete · "+missing.map(k=>rooms[k]).join(" and ")+" paused" :
    (state.mode!=="am" && !state.older && !state.late ? "More from Vake available" : "End of snapshot");
  byId("summary").classList.toggle("gap",missing.length>0);
  byId("summary").textContent = items.length + (items.length===1?" note · ":" notes · ") + message;
  const cards=byId("cards");
  cards.replaceChildren(...items.map(card));
  if (!items.length) cards.append(element("article",missing.length?"Resume a source to see its notes.":"No notes visible in this view."));
  const geVisible = state.mode!=="am" && !state.offline.ge;
  byId("older").hidden=!geVisible || state.older || state.late;
  byId("refresh").hidden=!geVisible || state.late;
  byId("undo").hidden=!Object.values(state.hidden).some(ids=>ids.length);
  drawSources();
}

for (const button of views) button.addEventListener("click", () => {
  state.mode=button.dataset.view;
  render();
});
byId("older").onclick=()=>{state.older=true;render();};
byId("refresh").onclick=()=>{state.late=true;render();};
byId("undo").onclick=()=>{state.hidden={ge:[],am:[]};render();};
for (const key in rooms) byId("send-"+key).onchange=()=>{byId("result").textContent="";};
byId("plan").onclick=()=>{
  const targets=Object.keys(rooms).filter(k=>byId("send-"+k).checked);
  byId("result").textContent=targets.length?targets.map(key=>{
    const policy=fixture.directories[key].entries[0].assignment.posting;
    return rooms[key]+" · "+(state.offline[key]?"unavailable":policy==="members"?"membership required":"registered writers");
  }).join(" / ")+". Nothing sent.":"Choose a destination first.";
};
byId("reset").onclick=()=>{
  state=initial();
  for (const key in rooms) byId("send-"+key).checked=false;
  byId("result").textContent="";
  render();
};
render();
