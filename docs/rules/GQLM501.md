# GQLM501 — complexity cost mode

Safety: manual. GraphQL-Ruby 2.5.3 added migration support for corrected
complexity merging. Set `complexity_cost_calculation_mode` to `:future` to adopt
it. Scores can become higher, so an application with a `max_complexity` may want
`:compare` first, which needs a `legacy_complexity_cost_calculation_mismatch`
method. Conditional configuration calls do not count as an explicit migration
policy.
