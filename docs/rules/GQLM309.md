# GQLM309 — `rescue_from`

Safety: manual. The legacy execution engine, removed in GraphQL-Ruby 2.0, used a
string that a handler returned as the message of an error. Later versions use
whatever the handler returns as the value of the field. To report an error,
raise or return a `GraphQL::ExecutionError`:

```ruby
rescue_from(ActiveRecord::RecordNotFound) do
  raise GraphQL::ExecutionError, "Not found"
end
```

The rule skips handlers that end with `raise`. It reports nothing when
`from_version`, which defaults to the version in
`Gemfile.lock`, is 2.0.0 or later.
