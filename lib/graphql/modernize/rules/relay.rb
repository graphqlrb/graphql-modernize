# frozen_string_literal: true

module GraphQL
  module Modernize
    module Rules
      class RelayMutationSuperclass < Base
        rule id: "GQLM201", safety: :unsafe, summary: "Migrate Relay::Mutation to RelayClassicMutation",
             removed_in: "2.0.0", docs: "docs/rules/GQLM201.md"
        node_pattern :class_node, "(class_node)"

        def on_match(node, _captures)
          return unless constant_source(node.superclass) == "GraphQL::Relay::Mutation"

          add_offense(node.superclass.location, message: "Migrate to RelayClassicMutation") do |rw|
            replace_constant(rw, node.superclass, "GraphQL::Schema::RelayClassicMutation")
          end
        end
      end

      class RelayConnectionType < Base
        rule id: "GQLM202", safety: :manual, summary: "Migrate ConnectionType.create_type to connection_type",
             removed_in: "2.0.0", docs: "docs/rules/GQLM202.md"
        node_pattern :call_node, "(call_node name: :create_type)"

        def on_match(node, _captures)
          return unless constant_source(node.receiver) == "GraphQL::Relay::ConnectionType"

          add_offense(node.location, message: "Migrate to the generated type's `connection_type` manually")
        end
      end

      class RelayNodeField < Base
        HELPERS = { field: "HasNodeField", plural_field: "HasNodesField" }.freeze
        FIELDS = { NodeField: "HasNodeField", NodesField: "HasNodesField" }.freeze

        rule id: "GQLM203", safety: :unsafe, summary: "Include HasNodeField instead of the shared Relay node fields",
             removed_in: "2.0.0", docs: "docs/rules/GQLM203.md"
        node_pattern :call_node, "(call_node)"
        node_pattern :constant_path_node, "(constant_path_node)", handler: :on_constant

        def on_match(node, _captures)
          return unless HELPERS.key?(node.name) && constant_source(node.receiver) == "GraphQL::Relay::Node"

          add_offense(node.location, message: "Include `GraphQL::Types::Relay::#{HELPERS[node.name]}` in the query")
        end

        def on_constant(node, _captures)
          return unless FIELDS.key?(node.name) && constant_source(node.parent) == "GraphQL::Types::Relay"

          replacement = "GraphQL::Types::Relay::#{FIELDS[node.name]}"
          call = @context.argument_call(node)
          unless call && call.name == :add_field && !call.receiver && !call.block && call.arguments.arguments.one?
            return add_offense(node.location, safety: :manual,
                                              message: "Include `#{replacement}` instead of this shared field")
          end

          add_offense(call.location, message: "Replace with `include #{replacement}`") do |rw|
            rw.replace(call.message_loc, "include")
            replace_constant(rw, node, replacement)
          end
        end
      end

      class DirectBaseConnection < Base
        rule id: "GQLM204", safety: :unsafe, summary: "Inherit from the generated BaseConnection",
             docs: "docs/rules/GQLM204.md"
        node_pattern :class_node, "(class_node)"

        def on_match(node, _captures)
          return unless constant_source(node.superclass) == "GraphQL::Types::Relay::BaseConnection"

          add_offense(node.superclass.location,
                      message: "Inherit from the application's `Types::BaseConnection`; generate it if there is none")
        end
      end

      class LoadApplicationObjectFailedError < Base
        OLD_NAME = "GraphQL::Schema::Resolver::LoadApplicationObjectFailedError"
        NEW_NAME = "GraphQL::LoadApplicationObjectFailedError"

        rule id: "GQLM205", safety: :safe, summary: "Update the LoadApplicationObjectFailedError constant path",
             since: "1.9.4", docs: "docs/rules/GQLM205.md"
        node_pattern :constant_path_node, "(constant_path_node name: :LoadApplicationObjectFailedError)"

        def on_match(node, _captures)
          return unless constant_source(node) == OLD_NAME

          add_offense(node.location, message: "Replace `#{OLD_NAME}` with `#{NEW_NAME}`") do |rw|
            replace_constant(rw, node, NEW_NAME)
          end
        end
      end
    end
  end
end
