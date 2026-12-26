# Monetisation policy

State: **planned**, no product exists. Checked against the Roblox documentation on 2026-12-24. Creating a product, setting a
price or enabling a sale needs the owner's explicit approval each time.

## Commitments

1. The whole story, every road and every car can be reached without paying.
2. No loot boxes, wheels, paid rerolls, paid luck or paid random shop refresh.
3. Nothing sold changes grip, power, damage, repair speed or matchmaking.
4. No false urgency, no countdown on a returning offer, no purchase prompt during driving or after a loss.
5. Price and content are visible before the prompt. A declined offer is not repeated in the same session.
6. In-game yen cannot be bought. This keeps paid currency out of any random or traded item.

## Allowed

| Type | Example | Roblox product |
|---|---|---|
| Cosmetic | paint finish, interior trim, plate frame | Pass |
| Convenience without advantage | more saved liveries, photo tools | Pass |
| Supporter pack | visible contents, cosmetic only | Developer product or pass |
| Private server | for clubs and training | Private server |

## Receipts

Developer products are granted only in the single server-side `MarketplaceService.ProcessReceipt` callback.
`PromptProductPurchaseFinished` is never used to grant.

1. Look up `PurchaseId` in the profile of `PlayerId`. If present, return `PurchaseGranted`.
2. Require the session lock on this profile. Without it return `NotProcessedYet`.
3. Write product and `PurchaseId` in the **same** `UpdateAsync` transaction.
4. Return `PurchaseGranted` only after that write succeeded. Any error or unknown product returns `NotProcessedYet`.

Reasons from the documentation: a callback may run on two servers at once, may repeat after a grant, has no timed retry
and runs again on rejoin or on the next purchase. A missing callback acknowledges receipts automatically, therefore no product may be
on sale before the callback is live. Purchase ids are kept without expiry.

Tests: repeat, two servers, store failure before and after the write, player leaves during the callback, unknown product.

## Policy checks

| Topic | Rule here |
|---|---|
| Paid random items | Not offered. If ever proposed: odds before purchase, `ArePaidRandomItemsRestricted` respected, new owner decision |
| Trading | Paid items are not tradable. If that changes, `IsPaidItemTradingAllowed` is required |
| Region and age | `PolicyService:GetPolicyInfoForPlayerAsync` is read before policy-relevant features; a failed call means restricted |
| Text and media | Only through Roblox filtering and moderation |

## Sources

* https://create.roblox.com/docs/production/monetization/paid-random-items.md
* https://create.roblox.com/docs/production/monetization/developer-products.md
* https://create.roblox.com/docs/reference/engine/classes/MarketplaceService.md
