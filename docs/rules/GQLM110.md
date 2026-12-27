# GQLM110 — removed constants

Safety: manual. GraphQL-Ruby 2.0 removed the legacy runtime and its classes, so
a reference to one raises a `NameError`. The message names the class that takes
its place, if there is one:

- type objects such as `GraphQL::ObjectType` became `GraphQL::Schema::Object`
  and the like;
- connection classes such as `GraphQL::Relay::BaseConnection` became
  `GraphQL::Pagination::Connection` and the like;
- `GraphQL::Execution::Execute::Skip` became `GraphQL::Execution::Skip`;
- `GraphQL::Schema::TimeoutMiddleware` became `GraphQL::Schema::Timeout`;
- middleware, the legacy instrumentation, and `GraphQL::Define` have no
  replacement.

The interfaces differ, so no correction is made. GQLM101 reports the types that
are built with `.define`.
