# GQLM314 — tracing plugins

Safety: safe. `use GraphQL::Tracing::DataDogTracing` and the plugins for
AppOptics, Appsignal, New Relic, Prometheus, Scout, and Statsd are deprecated.
GraphQL-Ruby replaces them with a trace module when the schema loads, so the
rule writes the same call. The options stay as they are.

```ruby
# Before
use GraphQL::Tracing::DataDogTracing, service: "api"

# After
trace_with GraphQL::Tracing::DataDogTrace, service: "api"
```

Calls with `legacy_tracing:` or a `**` splat are reported as manual, because
`legacy_tracing: true` keeps the old tracer.
