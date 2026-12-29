# Changelog

## Unreleased

- GQLM314 replaces `use GraphQL::Tracing::DataDogTracing` and six other tracing
  plugins with `trace_with` and the trace module.
- GQLM315, GQLM316 and GQLM317 report `tracer`, `instrument`, the
  `..._execution_strategy` settings, and the `nonblocking: true` option of
  Dataloader. GraphQL-Ruby logs a deprecation warning for each of them, but
  nothing reported them.
- GQLM304 reports `error_bubbling(false)` too, which logs the same warning as
  `error_bubbling(true)`.
- Start one process per job instead of one per file, and stop converting class
  names for each node and rule. A project with 4,243 Ruby files takes 5 seconds
  instead of 173 with the default number of jobs on a machine with 12 cores.
- GQLM109 replaces `GraphQL::STRING_TYPE` and the other scalar constants that
  GraphQL-Ruby 2.0 removed with `GraphQL::Types::String` and the like. Nothing
  reported them before.
- GQLM110 reports the other constants that GraphQL-Ruby 2.0 removed, such as
  `GraphQL::Relay::BaseConnection`, and names what takes their place.
- GQLM203 replaces `add_field(GraphQL::Types::Relay::NodeField)` with
  `include GraphQL::Types::Relay::HasNodeField`, which nothing reported before,
  and recommends that module for `GraphQL::Relay::Node.field` too.
- GQLM102 converts procs that read arguments such as `args[:id]`, keeps the
  indentation of bodies with several lines, and leaves string literals that span
  lines for manual migration instead of changing their content. An empty line
  comes before each new method. Fields named after a built-in method are left for
  manual migration too: `def class` broke every field of the type.
- GQLM103 leaves functions that define `call` or `initialize`, also in a
  subclass, for manual migration. Changing only the superclass left a `call` that never runs, and
  nothing reported it afterwards.
- GQLM309 says what changed about `rescue_from` and reports nothing for projects
  that already use GraphQL-Ruby 2.0 or later, or for handlers that end with
  `raise`. GQLM502 accepts schemas that set
  `default_page_size`. Neither offense could be resolved before.
- GQLM311, GQLM312 and GQLM313 report schemas without a policy for conflicting
  return types, conflicting fields and invalid variable usages. GraphQL-Ruby 2.5.3
  and 2.6.13 started to log warnings for such queries, and a future version will
  reject them.
- GQLM310 reports schemas that only define a `legacy_invalid_...` hook.
  GraphQL-Ruby does not call it until the setting is `true`.
- GQLM402 keeps `null: true` on fields with `resolver:`, `mutation:` or
  `subscription:`. Removing it made the field non-null if the class was.
- GQLM401 and GQLM402 remove nothing if a custom argument or field class uses
  `required` or `null` in its `initialize`, because it may change the default.
- `graphql-modernize --version` prints the version instead of "version unknown",
  and `--help` lists the commands.
- A target version such as `2.6` stands for the newest 2.6.x. It stopped with an
  error if `Gemfile.lock` had 2.6.17, and skipped the rules for 2.6.13.
- GQLM104 ignores calls with positional arguments, which the removed `to_graphql`
  and `graphql_definition` did not take.
- The `text`, `github` and `sarif` formats name files relative to the current
  directory. SARIF links each rule to its documentation.
- GQLM310 to GQLM313 and GQLM501 say what to set instead of "Choose a policy".
- `# graphql-modernize:disable` without rule names suppresses every rule. It
  stopped the command with a `NoMethodError`.
- `--format sarif` reports unused suppression directives. It stopped with
  `unknown rule: GQLM000`.
- GQLM102 converts fields of the same name in several types of one file in one
  run. More than three stopped with "rewrites did not converge". It also finds methods
  behind other macros, as in `memoize def name`, and no longer replaces them.
- A superclass is looked up from the innermost namespace, as Ruby does.
  `class Schema < Schema` and `Types::Base` for `Admin::Types::Base` were not
  recognized, so no rule checked those classes.
- GQLM307 no longer takes a `use` in an endless method for the configuration of
  the schema, and keeps the indentation of a call that it moves.
- Annotations of `--format github` show `property:` instead of `property%3A`.
- Columns count characters instead of bytes, so they are right after text such as
  `"名前"`.
- Rules check the interfaces that include an interface of the application, such as
  `include Types::BaseInterface`. They checked only modules that include
  `GraphQL::Schema::Interface` itself, so most interfaces were skipped. They
  also check subclasses of `GraphQL::Types::Relay::BaseConnection` and
  `BaseEdge`.
- GQLM402 also removes `null: true` from the fields of mutations and
  subscriptions.
- GQLM204 says to generate the base connection if the application has none.
- Removing an option such as `null: true` no longer damages a call with a heredoc. If the option stood on the line that
  opens the heredoc, its text was lost and the code after it could become part of the string. If it stood after the
  terminator, the command stopped and changed no file.
- Removing the last option of a call no longer stops the command if a comment is in front of the option and `do` after it.
- GQLM102 leaves a lambda on one line that opens a heredoc for manual migration. It stopped the command.
- Comments after a removed option stay. They can describe the next option.

## 0.1.0 - 2026-08-31

- Initial release.
