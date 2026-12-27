# GQLM312 — conflicting fields

Safety: manual. GraphQL-Ruby 2.6.13 began migrating toward rejecting queries
that select different fields, or one field with different arguments, under one
name in fragments that can apply to the same object.
Until the schema calls `allow_legacy_invalid_field_conflicts`,
GraphQL-Ruby runs these queries and logs a warning for each, and a future
version will reject them. Set it to `false` to reject them now, or to `true` and
define `legacy_invalid_field_conflicts` to find the clients that send them.
Conditional configuration calls do not count as an explicit migration policy.
