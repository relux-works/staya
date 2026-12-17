// Pure projection of prevalidated, synthetic observations. No network or signing.
export function project(fixture, pageNames, hidden = {}, blocked = []) {
  const byScope = new Map(Object.entries(fixture.directories).map(([key, directory]) =>
    [directory.entries[0].assignment.scope, {key, ...directory.entries[0].assignment}]));
  const visible = new Map();
  const snapshots = new Map();
  for (const name of pageNames) {
    const page = fixture.pages[name];
    const source = byScope.get(page.scope);
    if (!source || source.operator !== page.operator || source.revision !== page.revision ||
        source.policy_sha256 !== page.policy_sha256 || page.audience !== "public" ||
        page.observation.assurance !== "fixture") throw new Error("Unexpected source");
    if (snapshots.has(source.key) && snapshots.get(source.key) !== page.snapshot)
      throw new Error("Mixed snapshots");
    snapshots.set(source.key, page.snapshot);
    for (const {event, origin_scope} of page.items) {
      const origin = byScope.get(origin_scope);
      const tags = key => event.tags.filter(t => t[0] === key);
      const exactly = (key, value) =>
        JSON.stringify(tags(key)) === JSON.stringify([[key, "1", value]]);
      if (!origin || (origin_scope !== page.scope && !source.mirror_origins.includes(origin_scope)))
        throw new Error("Unappointed copy");
      if (!exactly("staya-scope", origin_scope) || !exactly("staya-audience", "public"))
        throw new Error("Ineligible note");
      if (hidden[source.key]?.includes(event.id) || blocked.includes(event.id)) continue;
      const item = visible.get(event.id) ?? {event, origin: origin.key, copies: []};
      if (!item.copies.includes(source.key)) item.copies.push(source.key);
      item.copies.sort();
      visible.set(event.id, item);
    }
  }
  return [...visible.values()].sort((a, b) =>
    b.event.created_at - a.event.created_at ||
      Number(a.event.id > b.event.id) - Number(a.event.id < b.event.id));
}

export function feed(fixture, state) {
  const scopes = state.mode === "both" ? ["ge", "am"] : [state.mode];
  const pages = [];
  const missing = [];
  for (const key of scopes) {
    if (state.offline[key]) missing.push(key);
    else if (key === "am") pages.push("am_first");
    else if (state.late) pages.push("ge_refresh");
    else pages.push(...(state.older ? ["ge_first", "ge_next"] : ["ge_first"]));
  }
  return {items: project(fixture, pages, state.hidden, state.blocked), missing};
}

export function retryDestinations({destinations, first, reconciled}) {
  return destinations.filter(k => first[k] === "unknown" && reconciled[k] === "absent");
}
