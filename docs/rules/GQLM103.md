# GQLM103 — `GraphQL::Function`

Safety: unsafe. Replaces `GraphQL::Function` with
`GraphQL::Schema::Resolver`. Review arguments, return type, and the resolver
method after applying because the two class APIs are not identical.

A class that defines `call` or `initialize` is left for manual migration. A
resolver is run through `resolve(**args)`, with the parent object in `object`
and the context in `context`, and GraphQL-Ruby creates it, so `call(obj, args,
ctx)` would never run. Fields then use `resolver: FindUser` instead of
`function: FindUser.new`.
