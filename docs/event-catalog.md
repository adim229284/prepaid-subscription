# Event catalogue

Every state change in `PrepaidSubscription` emits exactly one event, so an
indexer can rebuild subscription state from logs alone.

## PlanCreated

`PlanCreated(uint256 indexed planId, string name, uint64 periodSeconds, uint96 priceWei)`

Emitted once per plan by `createPlan`. `planId` is indexed so a client can
filter for a single plan; the name is left unindexed because of its dynamic
size.

## PlanUpdated

`PlanUpdated(uint256 indexed planId, uint64 periodSeconds, uint96 priceWei, bool enabled)`

Emitted by `updatePlan` after the struct is rewritten. Existing credits keep
the period length they were bought under; only later purchases see the new
value.

## SubscriptionExtended

`SubscriptionExtended(address indexed account, uint256 indexed planId, uint256 periods, uint64 expiry, uint256 paidWei)`

Emitted by `subscribe`. `periods` is the number of whole periods bought,
`expiry` is the resulting horizon and `paidWei` echoes `msg.value`. Summing
`paidWei` per account gives lifetime revenue for that account.

## Granted

`Granted(address indexed account, uint256 periods, uint64 expiry)`

Owner-initiated credit with no payment attached. The event carries no plan id
because the credit reuses the account's current plan, or `MIN_PERIOD` when the
account has never subscribed.

## PausedChanged and Withdrawal

`PausedChanged(bool paused)` fires on every `setPaused` call, including
redundant ones. `Withdrawal(address indexed to, uint256 amountWei)` is emitted
before the transfer, so a reverted transfer rolls the log back and leaves no
successful withdrawal record.
