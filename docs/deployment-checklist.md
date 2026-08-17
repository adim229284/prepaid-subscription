# Deployment checklist

Work through this list before pointing a client at a freshly deployed ledger.

## Before deployment

- Pin the compiler version. The tree is checked against 0.8.24 and the pragma
  floor is 0.8.20.
- Decide the owner address. It is immutable, so a wrong value means a redeploy.
- Confirm the plan catalogue: name, `periodSeconds` and `priceWei` per plan.
- Verify `MIN_PERIOD` and `MAX_PERIOD` still match the pricing policy.

## After deployment

- Call `createPlan` for every plan and check `planInfo` returns the same values.
- Subscribe from a throwaway key with the exact price; confirm `active` flips
  to true and `expiresAt` equals now plus one `periodSeconds`.
- Send a non-multiple payment and confirm it reverts with `InvalidPayment`.
- Disable a plan with `updatePlan` and confirm `subscribe` reverts with
  `PlanDisabled`.
- Call `setPaused(true)` and confirm purchases are blocked while `active` still
  reports existing credits.
- Withdraw a small amount and confirm the balance drops by exactly that value.

## Ongoing

- Watch `SubscriptionExtended` for renewal cadence and churn.
- Reconcile `collectedWei` against the contract balance after each withdrawal.
- Keep the owner key on a hardware wallet; every admin path is single-signer.
