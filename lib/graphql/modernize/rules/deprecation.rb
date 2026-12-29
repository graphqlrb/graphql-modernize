# frozen_string_literal: true

module GraphQL
  module Modernize
    module Rules
      module DeprecatedPluginRule
        private

        def remove_plugin(node, constant)
          return unless inside?(node, :schema)

          arguments = node.arguments&.arguments
          first_argument = arguments&.first
          return unless constant_source(first_argument) == constant

          if !arguments.one? || node.block || !standalone_line?(node)
            return add_offense(node.location, safety: :manual,
                                              message: "Remove `use #{constant}` manually and preserve side effects")
          end

          add_offense(node.location, message: "Remove `use #{constant}` because it is now the default") do |rw|
            rw.remove_line(node)
          end
        end
      end

      class InterpreterPlugin < Base
        include DeprecatedPluginRule

        rule id: "GQLM301", safety: :safe, summary: "Remove the now-default Interpreter plugin",
             since: "1.12.0", docs: "docs/rules/GQLM301.md"
        node_pattern :call_node, "(call_node receiver: nil name: :use)"

        def on_match(node, _captures)
          remove_plugin(node, "GraphQL::Execution::Interpreter")
        end
      end

      class AnalysisAstPlugin < Base
        include DeprecatedPluginRule

        rule id: "GQLM302", safety: :safe, summary: "Remove the now-default Analysis::AST plugin",
             since: "1.12.0", docs: "docs/rules/GQLM302.md"
        node_pattern :call_node, "(call_node receiver: nil name: :use)"

        def on_match(node, _captures)
          remove_plugin(node, "GraphQL::Analysis::AST")
        end
      end

      class ConnectionsPlugin < Base
        include DeprecatedPluginRule

        rule id: "GQLM303", safety: :safe, summary: "Remove the now-default Connections plugin",
             since: "1.12.0", docs: "docs/rules/GQLM303.md"
        node_pattern :call_node, "(call_node receiver: nil name: :use)"

        def on_match(node, _captures)
          remove_plugin(node, "GraphQL::Pagination::Connections")
        end
      end

      class ErrorBubbling < Base
        rule id: "GQLM304", safety: :manual, summary: "Remove `error_bubbling`",
             since: "2.2.7", docs: "docs/rules/GQLM304.md"
        node_pattern :call_node, "(call_node receiver: nil name: :error_bubbling)"

        def on_match(node, _captures)
          return unless inside?(node, :schema)

          case node.arguments&.arguments&.first
          when Prism::TrueNode
            add_offense(node.location, message: "`error_bubbling(true)` is deprecated without a replacement")
          when Prism::FalseNode
            add_offense(node.location, message: "Remove the deprecated `error_bubbling(false)`, which is the default " \
                                                "unless a parent schema sets it to `true`")
          end
        end
      end

      module RemovedPaginationSetting
        private

        def remove_setting(node, name)
          return unless node.name == name

          receiver = constant_source(node.receiver)
          return unless receiver == "GraphQL::Relay::ConnectionType"

          label = node.name.to_s.delete_suffix("=")
          value = node.arguments&.arguments&.first
          unless @context.top_level_statement?(node) && standalone_line?(node) && value && safe_to_discard?(value)
            return add_offense(node.location, safety: :manual,
                                              message: "Remove `#{label}` manually without discarding side effects")
          end

          add_offense(node.location, message: "Remove the obsolete `#{label}` setting") { |rw| rw.remove_line(node) }
        end
      end

      class BidirectionalPagination < Base
        include RemovedPaginationSetting

        rule id: "GQLM305", safety: :safe, summary: "Remove the legacy pagination setting",
             since: "1.13.10", docs: "docs/rules/GQLM305.md"
        node_pattern :call_node, "(call_node)"

        def on_match(node, _captures)
          remove_setting(node, :bidirectional_pagination=)
        end
      end

      class DefaultNodesField < Base
        include RemovedPaginationSetting

        rule id: "GQLM306", safety: :safe, summary: "Remove the legacy default_nodes_field setting",
             since: "1.13.10", docs: "docs/rules/GQLM306.md"
        node_pattern :call_node, "(call_node)"

        def on_match(node, _captures)
          remove_setting(node, :default_nodes_field=)
        end
      end

      class VisibilityPlugin < Base
        rule id: "GQLM307", safety: :unsafe, summary: "Add the Visibility plugin required by visible?",
             since: "2.4.0", docs: "docs/rules/GQLM307.md"
        node_pattern :class_node, "(class_node)"
        node_pattern :call_node, "(call_node receiver: nil name: :use)", handler: :on_visibility_call

        def on_match(node, _captures)
          context = context_for(node)
          return unless inside?(node, :schema)
          return if hierarchy.visible_definitions.empty? || !hierarchy.visibility_plugin_target?(context.class_name)

          return if hierarchy.visibility_plugin_ambiguous?(context.class_name)

          definition = hierarchy.visible_definitions.first
          message = "visible? (#{definition.path}:#{definition.line}) requires a Visibility plugin"
          migration_errors = config.rule_options(self.class.metadata.id).fetch("migration_errors", true)
          plugin = "use GraphQL::Schema::Visibility, migration_errors: #{migration_errors}"
          add_offense(node.location, message: message) { |rw| rw.insert_into_body(node, plugin, position: :end) }
        end

        def on_visibility_call(node, _captures)
          context = context_for(node)
          return unless inside?(node, :schema)

          plugin = constant_source(node.arguments&.arguments&.first)
          return unless %w[GraphQL::Schema::Visibility GraphQL::Schema::Warden].include?(plugin)
          if hierarchy.visibility_plugin_ambiguous?(context.class_name)
            return add_offense(node.location, safety: :manual,
                                              message: "Resolve conditional Visibility plugin configuration manually")
          end
          return unless plugin == "GraphQL::Schema::Visibility"
          return unless hierarchy.visibility_plugin_misplaced?(context.class_name, rewriter.source_file.path,
                                                               node.location.start_offset)

          message = "Move `use GraphQL::Schema::Visibility` after root type configuration"
          return add_offense(node.location, safety: :manual, message: message) if node.block || !standalone_line?(node)

          line_start = rewriter.source_file.line_start(node.location.start_offset)
          source = rewriter.dedent(rewriter.source_file.source.byteslice(line_start...node.location.end_offset))
          add_offense(node.location, message: message) do |rw|
            rw.remove_line(node)
            rw.insert_into_body(context.class_node, source, position: :end)
          end
        end
      end

      class TypeIndexKeys < Base
        rule id: "GQLM308", safety: :manual, summary: "Update for possible_types and references_to key changes",
             since: "2.3.5", docs: "docs/rules/GQLM308.md"
        node_pattern :call_node, "(call_node)"

        def on_match(node, _captures)
          receiver = node.receiver&.location&.slice
          return unless %i[possible_types references_to].include?(node.name)
          return unless (receiver == "self" && inside?(node, :schema)) || hierarchy.resolve_kind(receiver) == :schema

          add_offense(node.location, message: "Return keys changed from type-name strings to type classes")
        end
      end

      class RescueFrom < Base
        rule id: "GQLM309", safety: :manual, summary: "Review what rescue_from handlers return",
             docs: "docs/rules/GQLM309.md"
        node_pattern :call_node, "(call_node receiver: nil name: :rescue_from)"

        def on_match(node, _captures)
          return unless inside?(node, :schema)
          return if config.from_version && Gem::Version.new(config.from_version) >= Gem::Version.new("2.0.0")
          return if raises?(node.block)

          add_offense(node.location, message: "Review what this `rescue_from` handler returns; a string becomes " \
                                              "the value of the field, not an error message")
        end

        private

        def raises?(block)
          return false unless block.is_a?(Prism::BlockNode) && block.body.is_a?(Prism::StatementsNode)

          last = block.body.body.last
          last.is_a?(Prism::CallNode) && last.name == :raise && last.receiver.nil?
        end
      end

      # GraphQL-Ruby calls the `legacy_invalid_...` hooks only when the setting is true, so a hook is not a policy.
      module LegacyValidationRule
        def on_match(node, _captures)
          context = context_for(node)
          return unless inside?(node, :schema)

          setting = self.class::SETTING
          return if hierarchy.calls_for(context.class_name).any? { |call| call.direct && call.name == setting }

          add_offense(node.location, message: "Set `#{setting}` to `false` to reject the queries that a future " \
                                              "GraphQL-Ruby version rejects, or to `true` to handle them yourself")
        end
      end

      class EmptyUnionSelections < Base
        include LegacyValidationRule

        SETTING = :allow_legacy_invalid_empty_selections_on_union
        rule id: "GQLM310", safety: :manual, summary: "Choose a migration policy for empty Union selections",
             since: "2.5.3", docs: "docs/rules/GQLM310.md"
        node_pattern :class_node, "(class_node)"
      end

      class ReturnTypeConflicts < Base
        include LegacyValidationRule

        SETTING = :allow_legacy_invalid_return_type_conflicts
        rule id: "GQLM311", safety: :manual, summary: "Choose a migration policy for conflicting return types",
             since: "2.5.3", docs: "docs/rules/GQLM311.md"
        node_pattern :class_node, "(class_node)"
      end

      class FieldConflicts < Base
        include LegacyValidationRule

        SETTING = :allow_legacy_invalid_field_conflicts
        rule id: "GQLM312", safety: :manual, summary: "Choose a migration policy for conflicting fields",
             since: "2.6.13", docs: "docs/rules/GQLM312.md"
        node_pattern :class_node, "(class_node)"
      end

      class VariableUsages < Base
        include LegacyValidationRule

        SETTING = :allow_legacy_invalid_variable_usages
        rule id: "GQLM313", safety: :manual, summary: "Choose a migration policy for invalid variable usages",
             since: "2.6.13", docs: "docs/rules/GQLM313.md"
        node_pattern :class_node, "(class_node)"
      end

      class TracingPlugins < Base
        # Those for which `use` itself calls `trace_with` with the module.
        PLUGIN = /\AGraphQL::Tracing::(AppOptics|Appsignal|DataDog|NewRelic|Prometheus|Scout|Statsd)Tracing\z/
        rule id: "GQLM314", safety: :safe, summary: "Replace tracing plugins with `trace_with`",
             since: "2.2.6", docs: "docs/rules/GQLM314.md"
        node_pattern :call_node, "(call_node receiver: nil name: :use)"

        def on_match(node, _captures)
          plugin = node.arguments&.arguments&.first
          return unless inside?(node, :schema) && (platform = constant_source(plugin)&.[](PLUGIN, 1))

          trace = "GraphQL::Tracing::#{platform}Trace"
          message = "Use `trace_with #{trace}` instead of the deprecated plugin"
          if keyword_arguments(node, :legacy_tracing).any? || dynamic_keyword_arguments?(node)
            return add_offense(node.location, safety: :manual, message: message)
          end

          add_offense(node.location, message: message) do |rw|
            rw.replace(node.message_loc, "trace_with")
            replace_constant(rw, plugin, trace)
          end
        end
      end

      module DeprecatedSchemaCall
        private

        # A call with an argument that configures a schema, in its class or from elsewhere.
        def configures_schema?(node)
          return false unless node.arguments
          return inside?(node, :schema) if node.receiver.nil?

          hierarchy.resolve_kind(node.receiver.location.slice) == :schema
        end
      end

      class LegacyTracers < Base
        include DeprecatedSchemaCall

        rule id: "GQLM315", safety: :manual, summary: "Replace `tracer` and `instrument` with trace modules",
             since: "2.2.6", docs: "docs/rules/GQLM315.md"
        node_pattern :call_node, "(call_node)"

        def on_match(node, _captures)
          return unless %i[tracer instrument].include?(node.name) && configures_schema?(node)

          add_offense(node.location, message: "Move the hooks to a module and pass it to `trace_with`; " \
                                              "`#{node.name}` is deprecated")
        end
      end

      class ExecutionStrategies < Base
        include DeprecatedSchemaCall

        NAMES = %i[query_execution_strategy mutation_execution_strategy subscription_execution_strategy].freeze
        rule id: "GQLM316", safety: :manual, summary: "Remove custom execution strategies",
             since: "2.2.12", docs: "docs/rules/GQLM316.md"
        node_pattern :call_node, "(call_node)"

        def on_match(node, _captures)
          return unless NAMES.include?(node.name) && configures_schema?(node)

          add_offense(node.location, message: "`#{node.name}` is deprecated without a replacement")
        end
      end

      class NonblockingDataloader < Base
        rule id: "GQLM317", safety: :manual, summary: "Replace the nonblocking Dataloader with AsyncDataloader",
             since: "2.2.0", docs: "docs/rules/GQLM317.md"
        node_pattern :call_node, "(call_node receiver: nil name: :use)"

        def on_match(node, _captures)
          return unless inside?(node, :schema)
          return unless constant_source(node.arguments&.arguments&.first) == "GraphQL::Dataloader"
          return if keyword_arguments(node, :nonblocking).none? { |option| !option.value.is_a?(Prism::FalseNode) }

          add_offense(node.location, message: "Add the `async` gem and use `GraphQL::Dataloader::AsyncDataloader`; " \
                                              "`nonblocking: true` is deprecated")
        end
      end
    end
  end
end
