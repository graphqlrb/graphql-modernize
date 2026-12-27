# GQLM313 — invalid variable usages

Safety: manual. GraphQL-Ruby 2.6.13 began migrating toward rejecting
variables that do not fit their argument in cases that it missed before, such as
a nullable variable with a `= null` default in a non-null position.
Until the schema calls `allow_legacy_invalid_variable_usages`,
GraphQL-Ruby runs these queries and logs a warning for each, and a future
version will reject them. Set it to `false` to reject them now, or to `true` and
define `legacy_invalid_variable_usages` to find the clients that send them.
Conditional configuration calls do not count as an explicit migration policy.
