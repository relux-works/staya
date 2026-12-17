# Staya · reference implementation

One reader, two communities, replaceable operators. Start with a neighborhood in Tbilisi and another in Yerevan. Read either feed, bring them together and see which operator served each signed note.

**Development preview.** This repository contains the architecture and an offline public-stream reader. The viewer uses synthetic records from [Staya 0.1.0-draft.2](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/11-streams.md). Names, roles and assignments in the example have no production authority. Mobile distribution, live service bindings, posting, custody, messaging and field deployments are planned.

## Run the reader

Use Node.js 22 or newer. No package install, local server, account or network is required.

```sh
node tools/lab.mjs check
node tools/lab.mjs build
```

Open `build/staya.html` in a browser. Try hiding the Vake copy of the shared post. The Arabkir copy should remain visible. Disconnect Arabkir, switch back to both and restore it. Preview a destination without sending anything. Reset returns to the initial local state.

## Where to work

| Question | Source |
|---|---|
| What is implemented and what runs where? | [Reference architecture](docs/architecture.md) |
| How are authority, retries and private data handled? | [Integration contracts](docs/contracts.md) |
| What can teams build in parallel? | [Milestones and acceptance](docs/delivery.md) |
| How do the pieces connect? | [Architecture diagrams](diagrams/README.md) |
| Which protocol bytes are used? | [Source lock](sources.json) and [fixture attribution](fixtures/LICENSE.md) |

The [technical portal](https://relux-works.github.io/staya-landing/spec/) serves the English specification. Application-specific changes go through [staya-spec](https://github.com/relux-works/staya-spec). Reusable wire, identity and authority changes go through [seallink-spec](https://github.com/relux-works/seallink-spec).

## Tools

- `node tools/lab.mjs check` verifies the fixture digest, signed-event IDs, scope selection, expected ordered projections, interruption and retry examples. It writes a short report to stdout. The pinned specification runner verifies BIP-340 signatures. The offline viewer accepts only the exact prechecked corpus.
- `node tools/lab.mjs build` runs the same checks and writes a portable standalone reader to `build/staya.html`. Generated HTML stays out of Git.
- `mkdir -p build && dot -Tsvg diagrams/graphviz/operator-boundaries.dot -o build/operators.svg` renders a view with Graphviz. See the [diagram instructions](diagrams/README.md) for the second view.
