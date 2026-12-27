# GQLM311 — conflicting return types

Safety: manual. GraphQL-Ruby 2.5.3 began migrating toward rejecting queries
that select scalars of different types under one name, such as
`{ pet { ... on Cat { volume } ... on Dog { volume } } }` when one `volume` is an
`Int` and the other a `String`.
Until the schema calls `allow_legacy_invalid_return_type_conflicts`,
GraphQL-Ruby runs these queries and logs a warning for each, and a future
version will reject them. Set it to `false` to reject them now, or to `true` and
define `legacy_invalid_return_type_conflicts` to find the clients that send them.
Conditional configuration calls do not count as an explicit migration policy.
