# GQLM316 — execution strategies

Safety: manual. `query_execution_strategy`, `mutation_execution_strategy`, and
`subscription_execution_strategy` are deprecated without a replacement. Remove a
call that names `GraphQL::Execution::Interpreter`, which is the default. To run a
query in your own way, create it with `GraphQL::Query.new`.
