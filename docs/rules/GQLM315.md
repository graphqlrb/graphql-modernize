# GQLM315 — `tracer` and `instrument`

Safety: manual. `tracer` and `instrument` are deprecated. Write the hooks as
methods of a module that call `super`, and pass the module to `trace_with`.

```ruby
# Before
class QueryTimer
  def before_query(query) = query.context[:started] = Time.now
  def after_query(query) = Rails.logger.info(Time.now - query.context[:started])
end

instrument :query, QueryTimer.new

# After
module QueryTimer
  def execute_multiplex(multiplex:)
    started = Time.now
    super
  ensure
    Rails.logger.info(Time.now - started)
  end
end

trace_with QueryTimer
```

GraphQL-Ruby runs `before_query` and `after_query` around the whole multiplex,
whose queries are in `multiplex.queries`. `execute_query(query:)` surrounds the
fields of one query only, and does not run for a query that is invalid. For the
other methods, see `GraphQL::Tracing::Trace` and
<https://graphql-ruby.org/queries/tracing.html>.
