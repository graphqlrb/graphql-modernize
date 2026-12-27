# GQLM203 — Relay node field

Safety: unsafe. GraphQL-Ruby 2.0 removed the field objects that schemas shared.
`add_field(GraphQL::Types::Relay::NodeField)` becomes
`include GraphQL::Types::Relay::HasNodeField`, and `NodesField` becomes
`HasNodesField`. These modules exist since 1.13.

Other uses of the two constants, `GraphQL::Relay::Node.field`, and
`GraphQL::Relay::Node.plural_field` are reported only: include the module in the
query type and remove the old field.
