# Storage and gas notes

Numbers below come from solc 0.8.24 with the optimizer enabled at 200 runs and
were taken on a local EVM with the default gas schedule. They are guidance,
not guarantees: storage costs move with the chain and with access lists.

## Slot map

- Slot 0: `paused`, a single byte with nothing else packed beside it.
- Slot 1: `nextPlanId`.
- Slot 2: `collectedWei`.
- Slot 3 onward: `_plans`, one struct per id, with the name bytes in their own
  slot range.
- The `_expiry`, `_planOf` and `_periodsBought` mappings follow the struct
  array.

`owner` is immutable and therefore not stored at all; it is baked into the
runtime bytecode during construction.

## Measured costs

| Operation | Gas (approx) | Dominant term |
| --- | --- | --- |
| `createPlan`, new name | 118000 | name bytes plus struct write |
| `updatePlan` | 29000 | three storage updates |
| `subscribe`, first period | 71000 | expiry write plus counter write |
| `subscribe`, renewal | 46000 | warm expiry write |
| `active` | 2400 | one cold sload |
| `batchActive`, 32 accounts | 69000 | 32 cold sloads |

## Packing notes

`Plan` packs `periodSeconds` (8 bytes), `priceWei` (12 bytes) and `enabled`
(1 byte) into one word, leaving three bytes of headroom. Keeping `name` out of
that word avoids a second sload on every `subscribe`.

`uint64` timestamps are deliberate. They cap the horizon far beyond any
practical subscription while keeping each per-account record small, and
`PlanMath.extend` reverts rather than wrapping if a caller ever pushes past the
ceiling.
