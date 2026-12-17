# Integration decisions awaiting agreement

These are gates for future interoperability. The local kit runs without them. See the [integration findings](docs/seallink-integration.md) and [per-rule evidence](docs/field-evidence.md).

| Decision | Needed from | Current behavior |
|---|---|---|
| How can a relying executor select an agreed, versioned Staya action such as `care/read`? | SealLink Core and application profile owners | Unknown actions return `ACTION_UNSUPPORTED` without a journal write. Holder-selected copies remain available. |
| Which discovery and history service returns the full proof chain to a fresh independent reader? | SealLink SDK and proof service owners | The two operators use typed lookup and a lab-specific registration packet route. Missing bytes produce incomplete status. |
| How should production communities publish independently administered service and relay appointments? | SealLink and the participating communities | Local community pointers use fixture identities. The test circle cannot implicitly appoint a provider or confer a neighborhood role. |
| Which archive directory and retention receipt become interoperable? | SealLink Social and Staya | The exploratory SLSC commitment and signed local directories are isolated to the pilot. |
