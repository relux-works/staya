# Reproduce the protected-action boundary

The Staya [delegated-read example](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/vectors/records.json#L122-L146) and the pinned SealLink Core reference have distinct responsibilities. This probe asks the reference to dispatch three freshly signed synthetic requests. It reports only the action, target label, verdict, refusal and number of journal entries. No wallet, service or RPC endpoint is used.

Use an isolated checkout of [SealLink 4A](https://github.com/relux-works/seallink-spec/tree/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c). Activate a Python 3.13 environment containing the locked `tools/requirements-ci.txt` dependencies, including `jsonschema`. Place the [Staya draft.2 checkout](https://github.com/relux-works/staya-spec/tree/5d4ab477066bdffa279f3b84aa8aa280fe525726) beside it under `staya-spec`. Run the following from the SealLink root in that isolated workspace.

```sh
SEALLINK_ROOT="$(pwd -P)" python3.13 -I -B - ../staya-spec/vectors/records.json <<'PY'
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path("tools").resolve()))
import build_core_authority_v2_suite as core
from seallink_verifier import ChainView, FencedJournalV2, Tier1Verifier

rows = json.loads(Path(sys.argv[1]).read_bytes())
example = next(row["valid"] for row in rows if row["schema"] == "delegated-read")
fixture = core.Fixture()
for action, target in (
    ("agent/brief", core.TARGET),
    (example["action"], core.TARGET),
    (example["action"], example["resource"]),
):
    grant = fixture.grant(capabilities=[{"action": action, "target": target}])
    call = core.request(fixture, grant, action=action, target=target)
    journal = FencedJournalV2(core.JOURNAL_ID, chain_scope=core.SCOPE)
    api = Tier1Verifier(*core.SCOPE, enabled_profiles=frozenset({"seallink_v2"}),
                        operator_min_depth=1)
    result = api.admit_and_reserve_v2(
        call["invocation"], call["grant"], call["presentation"], ChainView(call["chain"]),
        call["executor_cfg"], journal, now_unix=core.NOW,
    )
    label = "reference target" if target == core.TARGET else "Staya resource"
    print(action, label, result.verdict, result.refusal_code or "-", "writes", journal.pos)
PY
```

The measured output on that input was

```text
agent/brief reference target ADMIT - writes 1
care/read reference target REFUSE ACTION_UNSUPPORTED writes 0
care/read Staya resource REFUSE ACTION_UNSUPPORTED writes 0
```

Only the action and target change. The fixture retains its ordinary arguments, seals and quota. These inputs establish the dispatch boundary. A positively qualified Staya care service would also need a registered target grammar and argument schema, exact recipient and field set, separate slot state, fresh policy checks, restart-safe reservation and authenticated settlement. Never substitute the registered control operation to obtain a successful care response.
