# GQLM109 — scalar constants

Safety: safe. GraphQL-Ruby 2.0 removed `GraphQL::BOOLEAN_TYPE`,
`GraphQL::FLOAT_TYPE`, `GraphQL::ID_TYPE`, `GraphQL::INT_TYPE`, and
`GraphQL::STRING_TYPE`. They become `GraphQL::Types::Boolean`,
`GraphQL::Types::Float`, `GraphQL::Types::ID`, `GraphQL::Types::Int`, and
`GraphQL::Types::String`, which exist since 1.8. Calls on a constant, such as
`!GraphQL::STRING_TYPE`, are reported for manual migration because the classes
do not have every method of the old objects.
