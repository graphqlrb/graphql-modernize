# frozen_string_literal: true

module GraphQL
  module Modernize
    module Rules
      Metadata = Data.define(:id, :safety, :summary, :since, :removed_in, :docs, :default_enabled)
      Pattern = Data.define(:node_type, :compiled, :handler)

      class Base
        class << self
          attr_reader :metadata, :patterns

          def rule(id:, safety:, summary:, since: nil, removed_in: nil, docs: nil, default_enabled: true)
            raise ArgumentError, "invalid rule id: #{id}" unless id.match?(/\AGQLM\d{3}\z/)
            raise ArgumentError, "invalid safety: #{safety}" unless %i[safe unsafe manual].include?(safety)

            @metadata = Metadata.new(id: id, safety: safety, summary: summary, since: since,
                                     removed_in: removed_in, docs: docs, default_enabled: default_enabled)
            RuleRegistry.register(self)
          end

          def node_pattern(node_type, pattern_source, handler: :on_match)
            @patterns ||= []
            @patterns << Pattern.new(node_type: node_type.to_sym,
                                     compiled: Astel::NodePattern.compile(pattern_source), handler: handler)
          end

          def node_types
            (@patterns || []).map(&:node_type).uniq
          end
        end

        attr_reader :offenses

        def initialize(context:, rewriter:, config:, suppression: nil, hierarchy: nil, edit_rules: {})
          @context = context
          @rewriter = rewriter
          @config = config
          @suppression = suppression
          @hierarchy = hierarchy
          @edit_rules = edit_rules
          @offenses = []
        end

        def visit(node)
          self.class.patterns.each do |pattern|
            next unless pattern.node_type == node.type

            captures = pattern.compiled.match(node)
            send(pattern.handler, node, captures) if captures
          end
        end

        private

        attr_reader :rewriter, :config, :hierarchy

        def add_offense(location, message:, safety: self.class.metadata.safety, &correction)
          return if @suppression&.suppressed?(self.class.metadata.id, location)

          offense = Offense.new(rule_id: self.class.metadata.id, location: location, message: message,
                                safety: safety, path: rewriter.source_file.path,
                                correctable: !correction.nil?)
          @offenses << offense
          return offense unless correction && correction_enabled?(safety)

          edit_count = rewriter.edits.length
          offense.corrected = rewriter.transaction(raise_on_conflict: true) { |rw| correction.call(rw) }
          rewriter.edits.drop(edit_count).each { |edit| @edit_rules[edit] = self.class.metadata.id }
          offense
        rescue Astel::Rewriter::ConflictError => e
          offense.conflicting_rule_id = @edit_rules.fetch(e.conflicting_edit, self.class.metadata.id)
          offense
        end

        def remove_options(rewriter, node, options)
          # The next iteration removes the others.
          options = options.last(1) if node.arguments.location.slice.match?(/#|<</)
          hash = keyword_hashes(node).find { |keywords| keywords.elements.include?(options.first) }
          return remove_option(rewriter, node, hash, options.first) if options.one?
          return rewriter.remove_list_elements(hash, options) if options.length < hash.elements.length

          sole = node.arguments.arguments.one? && !node.opening_loc
          return rewriter.remove(node.message_loc.end_offset...hash.location.end_offset) if sole

          rewriter.remove_list_element(node.arguments, hash)
        end

        def remove_option(rewriter, node, hash, option)
          elements = node.arguments.arguments.flat_map { |argument| argument.equal?(hash) ? hash.elements : [argument] }
          elements << node.block if node.block.is_a?(Prism::BlockArgumentNode)
          index = elements.index(option)
          following = elements[index + 1]
          return remove_before(rewriter, option, following) if following
          return if index.positive? && remove_last_line(rewriter, elements[index - 1], option)

          rewriter.remove_keyword_argument(node, option.key.unescaped.to_sym)
        end

        def remove_before(rewriter, option, following)
          from = option.location.start_offset
          to = option.location.end_offset
          comment = rewriter.source_file.comments.find do |item|
            (to...following.location.start_offset).cover?(item.location.start_offset)
          end
          # A comment after an option can describe the next one, so it stays.
          [comment, following].compact.each do |item|
            stop = item.location.start_offset
            return rewriter.remove(from...stop) if source_between(to, stop).strip == ","
          end

          # The text of a heredoc is between them.
          from -= 1 while [32, 9].include?(rewriter.source_file.source.getbyte(from - 1))
          rewriter.remove(from..(to + source_between(to, following.location.start_offset).b.index(",")))
        end

        # The line before the last option can end with a comment or the terminator of a heredoc. What follows the
        # option, such as `do` or `)`, then goes to the place of the comma before it.
        def remove_last_line(rewriter, previous, option)
          source = rewriter.source_file.source
          from = previous.location.end_offset
          between = source_between(from, option.location.start_offset)
          return if between.strip == ","

          line_end = source.b.index("\n", option.location.end_offset) || source.bytesize
          rest = source_between(option.location.end_offset, line_end).rstrip
          rewriter.replace(from..(from + between.b.index(",")), rest)
          line_start = rewriter.source_file.line_start(option.location.start_offset)
          rewriter.remove(line_start...[line_end + 1, source.bytesize].min)
        end

        def source_between(from, to) = rewriter.source_file.source.byteslice(from...to)

        def correction_enabled?(safety)
          safety == :safe || (safety == :unsafe && config.apply_unsafe)
        end

        def context_for(node)
          @context.context_at(node.location.start_offset)
        end

        def inside?(node, *kinds)
          context = context_for(node)
          kinds.include?(context&.graphql_kind) && !ClassHierarchy::DIRECT_KINDS.key?(context.class_name) &&
            !@context.executable_scope_at?(node.location.start_offset)
        end

        def standalone_line?(node)
          source = rewriter.source_file
          line_start = source.line_start(node.location.start_offset)
          line_end = source.line_end([node.location.end_offset - 1, node.location.start_offset].max)
          before = source.source.byteslice(line_start, node.location.start_offset - line_start)
          after = source.source.byteslice(node.location.end_offset, line_end - node.location.end_offset).lstrip
          before.strip.empty? && after.empty?
        end

        def safe_to_discard?(node)
          node.static_literal?
        end

        def keyword_arguments(node, name)
          keyword_hashes(node).flat_map(&:elements).select do |argument|
            argument.is_a?(Prism::AssocNode) && argument.key.is_a?(Prism::SymbolNode) &&
              argument.key.unescaped.to_sym == name
          end
        end

        def dynamic_keyword_arguments?(node)
          keyword_hashes(node).any? { |hash| hash.elements.any?(Prism::AssocSplatNode) }
        end

        def keyword_hashes(node) = node.arguments&.arguments&.grep(Prism::KeywordHashNode).to_a

        def constant_source(node)
          source = node&.location&.slice
          source&.delete_prefix("::")
        end

        def replace_constant(rewriter, node, replacement)
          prefix = node.location.slice.start_with?("::") ? "::" : ""
          rewriter.replace(node.location, "#{prefix}#{replacement}")
        end
      end
    end
  end
end
