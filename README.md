# prepaid-subscription

A prepaid subscription ledger for EVM chains. Plans are priced in wei per
period; `subscribe` credits whole periods to the caller and `active` reports
whether any paid time remains, with no off-chain indexer involved.

```console
$ git clone https://github.com/adim229284/prepaid-subscription
$ cd prepaid-subscription
$ ./tools/compile.sh
solc, the solidity compiler commandline interface
Version: 0.8.24+commit.e11b9ed9.Linux.g++
wrote build/PrepaidSubscription.bin
wrote build/PrepaidSubscription.abi
```

## How it works

1. The owner registers a plan with `createPlan(name, periodSeconds, priceWei)`.
2. A subscriber sends an exact multiple of the price to `subscribe(planId)`.
3. The contract credits the matching number of whole periods and stores the
   resulting expiry timestamp for the caller.
4. `active(addr)` compares that timestamp against `block.timestamp`.

Credits are additive. Renewing before expiry extends the stored horizon from
the existing expiry rather than from the current block, so an early renewal
never costs a subscriber paid time.

## Plans and pricing

A plan holds a name of 1 to 48 bytes, a period length between one hour and one
year, and a per-period price in wei. Plans are never deleted; `updatePlan` can
disable one, and `subscribe` then rejects it with `PlanDisabled`.

Payments must be exact multiples of the plan price. Overpayment reverts with
`InvalidPayment(sentWei, priceWei)` rather than being silently absorbed, which
keeps the contract balance equal to the sum of credited purchases.

## Contract surface

| Function | Mutability | Notes |
| --- | --- | --- |
| `createPlan` | nonpayable | owner only, validates name and period |
| `updatePlan` | nonpayable | owner only, can disable a plan |
| `subscribe` | payable | credits whole periods to `msg.sender` |
| `grant` | nonpayable | owner only, manual credit without payment |
| `active` | view | expiry strictly greater than now |
| `expiresAt` | view | raw uint64 horizon |
| `periodsRemaining` | view | whole periods left, floor division |
| `batchActive` | view | one flag per address in the input array |
| `planInfo` | view | flattened plan record |
| `withdraw` | nonpayable | owner only, bounded by contract balance |
| `setPaused` | nonpayable | owner only, blocks new purchases |

## Project layout

- `src/PrepaidSubscription.sol` holds the interface, the `PlanMath` library and
  the ledger contract.
- `tools/compile.sh` wraps solc and writes `build/*.bin` plus `build/*.abi`.
- `docs/gas-notes.md` records storage slots and measured costs.
- `docs/deployment-checklist.md` lists pre-flight steps for a fresh chain.

## Development and tests

The contract targets solc 0.8.20 or newer and imports nothing, so it compiles
standalone:

```console
$ solc --bin --abi src/PrepaidSubscription.sol -o build --overwrite
$ bash -n tools/compile.sh
```

There is no Foundry or Hardhat configuration in the tree; wire the contract
into whichever harness your deployment pipeline already uses.

## Limitations and license

Expiry is evaluated with `block.timestamp`, so a validator can shift the
boundary by seconds. Withdrawals are owner-controlled and credited time is not
refundable. Released under the MIT license; see `LICENSE`.
