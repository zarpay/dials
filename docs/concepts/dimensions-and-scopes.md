# Dimensions and Scopes

## Dimensions belong to the dial

Different dials vary along different axes. Bazario's fee varies by market;
its delivery threshold varies by market **and** platform; its banner copy
varies by locale; its kill switch must never vary at all. So dimensions
are declared per dial:

```ruby
dial :checkout_fee_bps, default: 250, type: :integer,
     dimensions: { market: { enum: %w[KE NG BD] } }

dial :free_delivery_threshold, default: 5_000, type: :integer,
     dimensions: { market: { enum: %w[KE NG BD] },
                 platform: { enum: %w[ios android web] } }

dial :welcome_banner, default: { "headline" => "Welcome" }, type: :json,
     dimensions: { locale: {} }        # open dimension: any non-empty string

dial :signups_enabled, default: true, type: :boolean   # no dimensions: global-only
```

A dimension with `enum:` validates every scope value against the list
(an `Array` or a callable resolved on first use — e.g.
`-> { ISO3166::Country.codes }`). An open dimension accepts any non-empty
string. Dimension values are compared as strings: `market: :KE` and
`market: "KE"` are the same scope.

One name is reserved: a dimension cannot be called `actor`. On the generated
`adjust_`/`clear_` methods scope travels as bare keywords next to `actor:`,
which must always mean attribution.

## Declaring dimensions IS the arming gate

A dial with no `dimensions:` cannot hold a scoped override — the write is
rejected, not ignored. The API enforces a process rule:

> Add the `dimensions:` declaration in the same PR as the code that reads the
> varied value.

Without the gate, an operator can create a "BD = 24" row that nothing
consumes. It silently does nothing today — and months later, when a reader
ships, the stale forgotten row suddenly takes effect in production. With the
gate, a scope cannot be configured before something consumes it, and the
diff that arms a dial is visible in review. The demo app pins its armed
dials in a registry-integrity spec
([`spec/dials/registry_spec.rb`](https://github.com/zarpay/dials/blob/main/demo/spec/dials/registry_spec.rb))
so arming one more dial fails a test until the pin is deliberately updated.

The same rule protects global-only dials: a kill switch declared
without `dimensions:` *cannot* be half-off in one market, even by a determined
operator with production console access to the API.

## The exact-scope rule

Reads, and writes to a dial without `partial_scopes:`, must name **every**
declared dimension:

```ruby
Dials.free_delivery_threshold(market: "KE", platform: "ios")   # ✓
Dials.free_delivery_threshold(market: "KE")                    # InvalidScope
Dials.free_delivery_threshold                                  # InvalidScope
Dials.signups_enabled(market: "KE")                            # InvalidScope
```

One sentence to remember: **a scoped override matches exactly, or you get the
global.** No precedence table, no "which partial wins" question, nothing to
misremember at 2am. That holds for every dial that doesn't opt into partial
scopes.

## No scope to give: `Dials.global`

One caller shape is legitimate and is not a lazy read: resolving a value for
a subject whose dimension is *unknowable* — a recipient with no resolvable
market, an anonymous visitor before any context exists. The honest answer
there is the **Global layer**: the stored global override when present, else
the code default — the same tail every un-overridden scope falls through to.

```ruby
Dials.global(:free_delivery_threshold)   # global override → code default
```

`Dials.global` names that question instead of leaving it inexpressible. It
never sees scoped overrides, and it does not loosen the exact-scope rule: a
caller that knows its scope must still pass it.

## Canonical scopes

Stored scopes are canonicalized — keys sorted, values stringified — so
`{ platform: :ios, "market" => "KE" }` and `{ market: "KE", platform: "ios" }`
are one scope, enforced by a unique index on `(dial_id, scope)`. A scope
written once can never be re-stored under a cosmetically different spelling.

## Partial scopes

Some dials fan out too far for one row per full scope: a discount set per
`(plan, market)` that should be 50% for one plan in every market
would need a row per country. Declare such a dial with `partial_scopes: true`
and a write may name any non-empty subset of its dimensions:

```ruby
dial :discount_bps, default: 0, type: :integer, partial_scopes: true,
     dimensions: { plan: %w[basic pro], market: -> { Market.codes } }

Dials.adjust_discount_bps(5_000, actor: admin, plan: "pro")               # pro, every market
Dials.adjust_discount_bps(2_000, actor: admin, plan: "pro", market: "NG") # pro in NG
Dials.discount_bps(plan: "pro", market: "KE")  # => 5000
Dials.discount_bps(plan: "pro", market: "NG")  # => 2000
```

Reads still name every dimension. A stored scope matches a read when every
pair it names appears in the read, and among matches:

1. The **most specific** wins: the one naming the most dimensions.
2. Ties break by the dial's **declared dimension order**. Declare `plan`
   before `market` and `{ plan: "pro" }` outranks `{ market: "KE" }` for
   a pro subscriber in KE.
3. No match falls through to the global, then the code default.

Rule 2 is the one operators have to hold in their heads, so declare the
dimension operators think of first, first. Partial scopes need two or more
dimensions: with one, the only partial scope is the global.

A clear may name any subset of the dimensions on every dial, so a partial
override stays removable after its dial drops `partial_scopes:`; until it is
cleared, it keeps resolving.
