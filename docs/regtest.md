# Local two-operator network

This is a reproducible lab for [the Staya public stream profile](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/11-streams.md). It runs entirely on one host after setup. Use synthetic data. Each client has the same publicly reproducible test signing identity. Never supply a real wallet or user key.

## Topology

| Unit | Vake · GE | Arabkir · AM |
|---|---|---|
| HTTP origin | `http://127.0.0.1:34760/staya/v1` | `http://127.0.0.1:34770/staya/v1` |
| Nostr relay | `ws://127.0.0.1:34761` | `ws://127.0.0.1:34771` |
| Namecoin RPC and P2P | 34762 and 34763 | 34772 and 34773 |
| Ledger role | Regtest funding, registrations, mining | Wallet disabled, receives blocks over P2P and checks the mined archive |
| Public storage | GE notes, cursor and archive files | Independent AM notes, cursor and archive files, including permitted GE copies |

One supervisor manages six children. Each operator has a separate HTTP process, a WebSocket relay, SQLite databases and its own Namecoin datadir. Both sides share the machine, lab implementation and synthetic issuer policy. A comparison on one machine cannot establish administrative independence.

## Bootstrap and lifecycle

The [offline Mac kit](../tools/offline/README.md) uses a different port range and separate application support directory. Build with `bash tools/build-offline-kit.sh` after obtaining the standard setup inputs. Set `STAYA_LOCAL_WHEELS` to a local directory containing the seven pinned arm64 and universal wheels to avoid a package-index lookup at build time. `STAYA_C_SOURCES` may point to the two pinned C source tarballs. `STAYA_NC_COPYING` may supply the [nc28.0 license](https://github.com/namecoin/namecoin-core/blob/nc28.0/COPYING). The final package carries its own inputs. At runtime the launcher supplies `STAYA_OFFLINE_WHEELS` and `STAYA_PROOF_INPUT` to setup. Installation must fail if a required input is missing.

For [registered public posts](publishing.md) the Vake relay verifies the actor's selected Nostr transport binding and the connection key. The service publishes its NIP-11 identity under `self`. The administrative `pubkey` has a separate role. The shared fixture writer remains available in the demonstration flow.

The [wallet pilot](identity-lab.md) adds separate holder-controlled names and signed profile records to the synthetic operator setup. The original service appointments and shared feed author retain fixture status. Network setup also installs and checks the pinned SealLink candidate. The isolated identity exercise uses `STAYA_LAB_BASE=35760`.

On Apple Silicon or Linux x86_64 install Python 3.13 with venv support, curl, tar and shasum. Run from the repository root.

```sh
sh network/setup.sh
network/staya up
network/staya status
curl -fsS http://127.0.0.1:34760/staya/v1/bootstrap
curl -fsS http://127.0.0.1:34770/staya/v1/lab
network/staya pause ge
network/staya resume ge
network/staya check
network/staya down
```

Setup creates `.temp/network-env`, installs the hashed wheels in `network/requirements.txt` and verifies the Namecoin 28.0 binary archive against the [published Guix checksums](https://github.com/namecoin/guix.sigs/tree/9a4df23a6ce1ab79b140e7d16f914881e5de406e/28.0). The two extracted executables stay under `.temp/nc28/bin` and receive local ad hoc signatures on macOS. To use an existing installation instead, export `NAMECOIN_BIN` pointing to the directory containing both binaries before setup and every lab command. The lab always specifies regtest, a separate data directory and loopback ports. No system service or external DNS seed is required.

`up` starts or resumes the stack. Use `run` instead for foreground operation. Logs, process IDs, the disposable wallet and registrations persist in `.temp/regtest/`. Keep that directory private. Use a different empty absolute `STAYA_LAB_DIR` for a fresh exercise after stopping the existing stack. Leave the binary and state paths consistent across commands. `pause` and `resume` affect just the selected HTTP process and relay. The two nodes continue to sync. Use `down` then `up` to recover a stopped node. No launch agent is installed.

## What is on the chain

The writer mines spendable regtest outputs, registers `id/staya-lab-ge`, `id/staya-lab-am` and `id/staya-lab-writer` through `name_new` and `name_firstupdate`, with at least 12 confirmations before reveal. It renews names approaching the 30-block lease during explicit mining. The two community values bind the lab assignment digests and relay public keys. The writer value identifies the fixture key and its laboratory membership. A public note is admitted only after the local node observes the expected names and a consistent tip.

The operator checks the ledger locally. The [Swift reader](regtest-reader.md) verifies individual transaction paths for public archives, pet cards and wallet-authored posts against both local Namecoin peers. The draft profile's HTTPS and WSS assignment hints remain synthetic, with an explicit fixed mapping to loopback. No client follows those external hints. Community authority and the assurance marker remain `fixture`. The [identity pilot](identity-lab.md) checks registered controller records and selected certificates. Production SPV qualification and operator independence remain open. See [the pinned dependency boundary](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/DEPENDENCIES.md).

## Relay and interruption exercises

The relay implements a bounded [NIP-01](https://github.com/nostr-protocol/nips/blob/adf7c72659a9b4e61231bbf042b9af31e66bd082/01.md) subset for kind 1 notes and [selected kind 30079 manifests](publishing.md#discover-a-signed-manifest). It accepts native clients with no browser Origin header. Use REQ filters for IDs, authors, kinds, since, until and limit. [NIP-11](https://github.com/nostr-protocol/nips/blob/adf7c72659a9b4e61231bbf042b9af31e66bd082/11.md) exposes service identity. [NIP-42](https://github.com/nostr-protocol/nips/blob/adf7c72659a9b4e61231bbf042b9af31e66bd082/42.md) challenges and public notes use separate signed events. Only a registered test author can publish. REQ and EOSE allow public reads. The relay has a lab cap of 2,048 notes.

The AM worker checks the GE service key against its own node and pulls authorized public copies via WebSocket. Both the assignment and an extra signed `["staya-mirror","1",arabkir_scope]` tag must permit the copy. This tag is a lab convention. A separate local-only note remains in Vake. An outage is visible only for the affected projection. Test a second page, a changed policy, an invalid scope, an unauthorized audience, a bad signature and an already-accepted write with `check`. It pauses GE, reads the retained copy on AM and resumes GE. The check changes lab state and mines two archive transactions.

## Archive and verification

Run `network/staya anchor ge` or `network/staya anchor am` to snapshot the local public stream and mine one SLSC commitment. Read back the public pack through `GET /staya/v1/archives/{root}`, where root is the final 64 hex characters of the printed commitment. This is a laboratory pack shape. The files under `archives/` and `roots/` retain signed events, descriptor, separate announcement and receipt. The AM node independently reads the confirmed transaction. The check verifies the exact 38-byte payload, signature, event set, archive byte digest and transaction block. A changed note must fail. Later snapshots reference the preceding announcement. This experiment does not establish an exhaustive archive or independent remote retention.

For native build and test commands see [Apple clients](../clients/apple/README.md). The Linux CI job runs the same process exercise on a disposable runner. No personal data, signing material, prepared chain state, generated app or third-party implementation is checked in.

For signed head discovery, archive replication, independent reconstruction and gap handling see [the archive guide](archive-lab.md). An explicit archive import serves the original public scope. The receiving relay retains its own room policy.
