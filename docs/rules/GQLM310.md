# GQLM310 — empty Union selections

Safety: manual. GraphQL-Ruby 2.5.3 began migrating toward rejecting Union
fields without subselections, such as `{ pet }`.
Until the schema calls `allow_legacy_invalid_empty_selections_on_union`,
GraphQL-Ruby runs these queries and logs a warning for each, and a future
version will reject them. Set it to `false` to reject them now, or to `true` and
define `legacy_invalid_empty_selections_on_union_with_type` to find the clients that send them.
Conditional configuration calls do not count as an explicit migration policy.
