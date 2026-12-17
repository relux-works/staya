// Offline consumer of one pinned public corpus. No network inputs.
import { readFileSync, mkdirSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { strict as assert } from "node:assert";
import { feed, project, retryDestinations } from "../web/model.mjs";

const root = new URL("../", import.meta.url);
const read = file => readFileSync(new URL(file, root), "utf8");
const digest = value => createHash("sha256").update(value).digest("hex");
const pin = JSON.parse(read("sources.json")).spec;
const raw = read("fixtures/streams.json");
assert.equal(digest(raw), pin.sha256, "fixture pin");
const f = JSON.parse(raw);
assert.equal(f.profile, pin.profile);

// This independently recomputes the NIP-01 ID. Upstream verifies each signature.
for (const directory of Object.values(f.directories)) {
  const {community, room, scope} = directory.entries[0].assignment;
  assert.equal(scope, digest(JSON.stringify({community, room})));
}
for (const page of Object.values(f.pages)) {
  for (const {event:e} of page.items)
    assert.equal(e.id, digest(JSON.stringify([0,e.pubkey,e.created_at,e.kind,e.tags,e.content])));
}

// Duplicate eligible copies merge. Hiding one serving copy preserves the other.
assert.deepEqual(f.cases.map(c=>c.id),["combined","single","local-hide","account-block","offline","empty","late"]);
for (const c of f.cases) {
  const list = project(f,c.pages,c.hide,c.blocked);
  assert.deepEqual(list.map(i=>i.event.id),c.expected,c.id);
  for (const [id, keys] of Object.entries(c.copies ?? {}))
    assert.deepEqual(list.find(x=>x.event.id===id).copies,keys,c.id);
}
assert.deepEqual(retryDestinations(f.retry),f.retry.expected_retry);
assert.deepEqual(retryDestinations({...f.retry, reconciled:{am:"unknown"}}),[]);

// The state survives an isolated view and a single-source outage.
const state = {mode:"both", offline:{}, older:true};
const initial = feed(f,state);
assert.deepEqual(feed(f,{...state,offline:{am:true}}).missing,["am"]);
assert.equal(feed(f,{...state,mode:"am"}).items.length,2);
assert.deepEqual(feed(f,state),initial);
assert.equal(initial.items.length,3);
assert.deepEqual(feed(f,{...state,offline:{ge:true,am:true}}),{items:[],missing:["ge","am"]});

// A private example, a disallowed mirror and mixed snapshots each fail distinctly.
const bad = structuredClone(f);
bad.pages.am_first.items.push(f.excluded);
assert.throws(()=>project(bad,["am_first"]),/Ineligible note/);
bad.pages.ge_first.items.push(f.pages.am_first.items.find(i=>i.origin_scope===f.pages.am_first.scope));
assert.throws(()=>project(bad,["ge_first"]),/Unappointed copy/);
assert.throws(()=>project(f,["ge_first","ge_refresh"]),/Mixed snapshots/);
assert.equal(read("fixtures/streams.json"),raw);
console.log("Seven public projections, event IDs, replay, audience and outage controls passed.");

if (process.argv[2] === "build") {
  const template = read("web/index.html");
  const model = read("web/model.mjs").replace(/^export /gm,"");
  // Pack only public pages and the controls needed by the offline viewer.
  const data = JSON.stringify({directories:f.directories,pages:f.pages,retry:f.retry}).replaceAll("<","\\u003c");
  const html = template.replace("/*STYLE*/",()=>read("web/style.css"))
    .replace("/*APP*/",()=>model+"\nconst fixture = "+data+";\n"+read("web/view.js"));
  assert(!html.includes(f.excluded.event.id));
  mkdirSync(new URL("build/", root), {recursive:true});
  writeFileSync(new URL("build/staya.html",root),html);
  console.log("Open build/staya.html");
} else if (process.argv[2] !== "check") {
  throw new Error("Choose check or build");
}
