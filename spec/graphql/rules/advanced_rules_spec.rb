# frozen_string_literal: true

require "tmpdir"
require "fileutils"

RSpec.describe "advanced migration rules" do
  it "applies unsafe superclass migrations only when requested" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    expect_correction(
      GraphQL::Modernize::Rules::FunctionSuperclass,
      "class FindUser < GraphQL::Function\nend\n",
      "class FindUser < GraphQL::Schema::Resolver\nend\n",
      config: config
    )
    expect_correction(
      GraphQL::Modernize::Rules::RelayMutationSuperclass,
      "class UpdateUser < GraphQL::Relay::Mutation\nend\n",
      "class UpdateUser < GraphQL::Schema::RelayClassicMutation\nend\n",
      config: config
    )
    expect_correction(
      GraphQL::Modernize::Rules::FunctionSuperclass,
      "class FindUser < ::GraphQL::Function\nend\n",
      "class FindUser < ::GraphQL::Schema::Resolver\nend\n",
      config: config
    )
  end

  it "leaves functions with logic of their own or in a subclass for manual migration" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    [
      "class FindUser < GraphQL::Function\n  def call(obj, args, ctx) = obj\nend\n",
      "class FindUser < GraphQL::Function\n  def initialize(model) = @model = model\nend\n",
      "class Base < GraphQL::Function\nend\nclass Echo < Base\n  def call(obj, args, ctx) = obj\nend\n"
    ].each do |code|
      offenses, rewriter = run_rule(GraphQL::Modernize::Rules::FunctionSuperclass, code, config: config)
      expect(offenses.map { |offense| [offense.rule_id, offense.safety] }).to eq([["GQLM103", :manual]])
      expect(rewriter.rewrite).to eq(code)
    end
  end

  it "reports other constants that were removed" do
    code = <<~RUBY
      class KeysetConnection < GraphQL::Relay::BaseConnection
      end
      UserType = GraphQL::ObjectType.define {}
      value.is_a?(::GraphQL::Execution::Execute::Skip)
      GraphQL::Define::DefinedObjectProxy
      GraphQL::Schema::Argument
      Other::GraphQL::ObjectType
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::RemovedConstant, code)

    removed = "was removed in GraphQL-Ruby 2.0"
    expect(offenses.map(&:message)).to eq(
      ["`GraphQL::Relay::BaseConnection` #{removed}; `GraphQL::Pagination::Connection` takes its place",
       "`GraphQL::Execution::Execute::Skip` #{removed}; `GraphQL::Execution::Skip` takes its place",
       "`GraphQL::Define` #{removed}"]
    )
    expect(rewriter.rewrite).to eq(code)
  end

  it "includes the modules that replace the shared Relay node fields" do
    code = <<~RUBY
      class QueryType < Types::BaseObject
        add_field(GraphQL::Types::Relay::NodeField)
        add_field ::GraphQL::Types::Relay::NodesField
        field :item, field: GraphQL::Types::Relay::NodeField
        field :nodes, field: GraphQL::Relay::Node.plural_field
      end
    RUBY
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::RelayNodeField, code, config: config)

    expect(offenses.map(&:safety)).to eq(%i[unsafe unsafe manual unsafe])
    expect(rewriter.rewrite(validate: :parse)).to eq(<<~RUBY)
      class QueryType < Types::BaseObject
        include(GraphQL::Types::Relay::HasNodeField)
        include ::GraphQL::Types::Relay::HasNodesField
        field :item, field: GraphQL::Types::Relay::NodeField
        field :nodes, field: GraphQL::Relay::Node.plural_field
      end
    RUBY
  end

  it "detects manual legacy migrations without editing" do
    cases = {
      GraphQL::Modernize::Rules::DefineDsl => "UserType = GraphQL::ObjectType.define do\nend\n",
      GraphQL::Modernize::Rules::DeprecatedDefinitionCall => "type.to_graphql\n",
      GraphQL::Modernize::Rules::QueryArgumentsConstant => "GraphQL::Query::Arguments.new\n",
      GraphQL::Modernize::Rules::RelayConnectionType => "GraphQL::Relay::ConnectionType.create_type(User)\n",
      GraphQL::Modernize::Rules::RelayNodeField => "GraphQL::Relay::Node.field\n"
    }
    cases.each do |rule, code|
      offenses, rewriter = run_rule(rule, code)
      expect(offenses.map(&:rule_id)).to eq([rule.metadata.id])
      expect(rewriter.rewrite).to eq(code)
    end
  end

  it "reports only the legacy conversion calls that GraphQL-Ruby had" do
    code = "to_graphql(node)\ntype.graphql_definition(silence_deprecation_warning: true)\n"
    offenses, = run_rule(GraphQL::Modernize::Rules::DeprecatedDefinitionCall, code)

    expect(offenses.map { |offense| offense.location.start_line }).to eq([2])
  end

  it "does not report legacy conversion internals on framework base classes" do
    code = <<~RUBY
      module GraphQL
        class Schema
          def deprecated_graphql_definition
            graphql_definition(silence_deprecation_warning: true)
          end
        end
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::DeprecatedDefinitionCall, code)

    expect(offenses).to be_empty
    expect(rewriter.rewrite).to eq(code)
  end

  it "converts a self-contained resolve lambda to a method before private" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    before = <<~RUBY
      class UserType < Types::BaseObject
        field :posts, [PostType], null: false, resolve: ->(obj, _args, ctx) {
          obj.posts.where(context: ctx)
        }

        private

        def helper = true
      end
    RUBY
    after = <<~RUBY
      class UserType < Types::BaseObject
        field :posts, [PostType], null: false

        def posts(**)
          object.posts.where(context: context)
        end

        private

        def helper = true
      end
    RUBY

    expect_correction(GraphQL::Modernize::Rules::ResolveFieldOption, before, after, config: config)
  end

  it "passes on arguments whose legacy key equals the Ruby name" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    before = <<~'RUBY'
      class QueryType < Types::BaseObject
        field :user, UserType, resolve: ->(_obj, args, ctx) { User.find(args[:id], ctx["viewer"]) } do
          argument :id, ID
        end
        field :label, String, resolve: ->(obj, params, _ctx) do
          size = params["size"]

          if size
            "#{obj.name} #{size} #{params[:unit]}"
          end
        end
      end
    RUBY
    after = <<~'RUBY'
      class QueryType < Types::BaseObject
        field :user, UserType do
          argument :id, ID
        end
        field :label, String

        def user(**args)
          User.find(args[:id], context["viewer"])
        end

        def label(**params)
          size = params[:size]

          if size
            "#{object.name} #{size} #{params[:unit]}"
          end
        end
      end
    RUBY

    expect_correction(GraphQL::Modernize::Rules::ResolveFieldOption, before, after, config: config)
  end

  it "downgrades resolve forms that cannot be converted without changing semantics" do
    detected = [
      "resolve: -> { 1 }",
      "resolve: lambda { 1 }",
      "resolve: proc { 1 }",
      "resolve: method(:resolve_name)",
      "resolve: RESOLVER",
      "resolve: ->(*) { 1 }",
      "resolve: ->(_object, _arguments, _context) { external }",
      "resolve: -> do\n      1\n    end",
      "resolve: ->(object, **) { object }",
      "resolve: ->(obj, args, ctx) { args[:userId] }",
      "resolve: ->(obj, args, ctx) { args[:user_id] }",
      "resolve: ->(obj, args, ctx) { args[obj.key] }",
      "resolve: ->(obj, args, ctx) { args.to_h }",
      "resolve: ->(obj, args, ctx) { args[:input][:name] }",
      "resolve: ->(obj, args, ctx) { input = args[:input]; input['userId'] }",
      "resolve: ->(obj, object, ctx) { object[:id] }",
      "resolve: ->(obj, _args, ctx) {\n      obj.name + \"a\n        b\"\n    }",
      "resolve: ->(obj, args, ctx) { helper(obj) }",
      "resolve: ->(obj, args, ctx) { obj.items.map { |item| item.id } }",
      "resolve: ->(obj, args, ctx) { obj = obj.parent; obj.name }",
      "resolve: ->(obj, args, ctx) { object = obj.parent; ctx[object.id] }",
      "resolve: ->(obj, args, ctx) { context = ctx.merge(admin: true); obj.name if context[:admin] }",
      "resolve: ->(obj, args, ctx) { super() }",
      "resolve: ->(obj, args, ctx) { next obj.name }",
      "resolve: ->(obj, args, ctx) {\n      # keep this comment\n      obj.name\n    }"
    ]
    detected.each do |option|
      code = "class UserType < Types::BaseObject\n  field :name, String, #{option}\nend\n"
      offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, code)
      expect(offenses.map(&:rule_id)).to eq(["GQLM102"])
      expect(offenses.first.safety).to eq(:manual)
      expect(rewriter.rewrite).to eq(code)
    end

    %i[object context initialize raw_value class hash method].each do |field_name|
      code = "class UserType < Types::BaseObject\n  field :#{field_name}, String, " \
             "resolve: ->(obj, _args, _ctx) { obj.public_send(:#{field_name}) }\nend\n"
      offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, code)
      expect(offenses.map(&:safety)).to eq([:manual])
      expect(rewriter.rewrite).to eq(code)
    end

    ignored = [
      "class Form\n  field :name, String, resolve: -> { 1 }\nend\n",
      "object.field :name, String, resolve: -> { 1 }\n",
      "# field :name, String, resolve: -> { 1 }\n",
      "\"field :name, String, resolve: -> { 1 }\"\n",
      "{ field: :name, resolve: -> { 1 } }\n",
      "resolve(field: :name)\n",
      "class UserType < Types::BaseObject\n  field :name, String\nend\n",
      "class UserType < Types::BaseObject\n  self.field :name, String, resolve: -> { 1 }\nend\n",
      "class UserType\n  field :name, String, resolve: -> { 1 }\nend\n",
      "field(:name, String, resolve: -> { 1 })\n"
    ]
    ignored.each do |code|
      offenses, = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, code)
      expect(offenses).to be_empty
    end
  end

  it "does not generate a resolver method that already exists" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    code = <<~RUBY
      class UserType < Types::BaseObject
        field :name, String, resolve: ->(obj, _args, _ctx) { obj.name }
        field :other, String, resolve: ->(obj, _args, _ctx) { obj.other }
        field :nickname, String, resolve: ->(obj, _args, _ctx) { obj.nickname }
        field :nested, String, resolve: ->(obj, _args, _ctx) { obj.nested }
        field :hidden, String, resolve: ->(obj, _args, _ctx) { obj.hidden }

        attr :other
        alias nickname other
        begin
          def nested = object.nested
        end
        private attr_reader :hidden
        private def name = object.name
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, code, config: config)

    expect(offenses.map(&:safety)).to eq(%i[manual manual manual manual manual])
    expect(rewriter.rewrite).to eq(code)
  end

  it "does not partially convert duplicate resolve options" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        field :name, String,
              resolve: ->(obj, _args, _ctx) { obj.first },
              resolve: ->(obj, _args, _ctx) { obj.last }
        field :other, String, **options,
              resolve: ->(obj, _args, _ctx) { obj.other }
      end
    RUBY
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, code, config: config)

    expect(offenses.map(&:safety)).to eq(%i[manual manual])
    expect(rewriter.rewrite).to eq(code)
  end

  it "rewrites parameter references by byte offset in UTF-8 source" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    before = <<~RUBY
      class UserType < Types::BaseObject
        field :label, String, resolve: ->(obj, _args, ctx) { "café: \#{obj.name} / \#{ctx[:locale]}" }
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, before, config: config)
    rewritten = rewriter.rewrite(validate: :parse)

    expect(offenses.first).to be_corrected
    expect(rewritten).to include("\"café: \#{object.name} / \#{context[:locale]}\"")
  end

  it "adds Visibility after schema configuration and remains idempotent" do
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "app/graphql"))
      schema = File.join(root, "app/graphql/schema.rb")
      type = File.join(root, "app/graphql/type.rb")
      File.write(schema, "class AppSchema < GraphQL::Schema\n  query Types::Query\nend\n")
      File.write(type, "class UserType < Types::BaseObject\n  def self.visible?(_ctx) = true\nend\n")
      config = GraphQL::Modernize::Config.new(root: root, apply_unsafe: true)
      application = GraphQL::Modernize::Application.new(
        config: config,
        rules: [GraphQL::Modernize::Rules::VisibilityPlugin],
        jobs: 1
      )

      result = application.run
      rewritten = result.files.find { |file| file.source_file.path == schema }.rewritten

      expect(rewritten).to include("query Types::Query\n  use GraphQL::Schema::Visibility, migration_errors: true")
      expect(result.files.flat_map(&:offenses).map(&:rule_id)).to eq(["GQLM307"])
    end
  end

  it "does not infer application visibility requirements from framework definitions" do
    code = <<~RUBY
      module GraphQL
        class Schema
          def self.visible?(_context) = true
        end
      end

      class AppSchema < GraphQL::Schema
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, code,
                                  config: GraphQL::Modernize::Config.new(apply_unsafe: true))

    expect(offenses).to be_empty
    expect(rewriter.rewrite).to eq(code)
  end

  it "does not infer visibility requirements from instance methods" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        def visible?(_context) = true
      end

      class AppSchema < GraphQL::Schema
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, code,
                                  config: GraphQL::Modernize::Config.new(apply_unsafe: true))

    expect(offenses).to be_empty
    expect(rewriter.rewrite).to eq(code)
  end

  it "does not accept receiver calls as schema migration configuration" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        def self.visible?(_context) = true
      end

      class AppSchema < GraphQL::Schema
        helper.use GraphQL::Schema::Visibility
        helper.complexity_cost_calculation_mode :legacy
      end
    RUBY
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    visibility, = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, code, config: config)
    complexity, = run_rule(GraphQL::Modernize::Rules::ComplexityCostMode, code, config: config)

    expect(visibility.map(&:rule_id)).to eq(["GQLM307"])
    expect(complexity.map(&:rule_id)).to eq(["GQLM501"])
  end

  it "does not accept conditional calls as schema migration configuration" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        def self.visible?(_context) = true
      end

      class AppSchema < GraphQL::Schema
        use GraphQL::Schema::Visibility if enabled
        complexity_cost_calculation_mode :legacy if enabled
      end
    RUBY
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    visibility, visibility_rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, code, config: config)
    complexity, = run_rule(GraphQL::Modernize::Rules::ComplexityCostMode, code, config: config)

    expect(visibility.map(&:rule_id)).to eq(["GQLM307"])
    expect(visibility.map(&:safety)).to eq([:manual])
    expect(visibility_rewriter.rewrite).to eq(code)
    expect(complexity.map(&:rule_id)).to eq(["GQLM501"])

    warden = code.sub("GraphQL::Schema::Visibility", "GraphQL::Schema::Warden")
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, warden, config: config)
    expect(offenses.map(&:safety)).to eq([:manual])
    expect(rewriter.rewrite).to eq(warden)
  end

  it "moves existing Visibility after root types without changing conditional setup" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    before = <<~RUBY
      class AppSchema < GraphQL::Schema
        use GraphQL::Schema::Visibility, preload: true
        query Types::Query
      end
    RUBY
    after = <<~RUBY
      class AppSchema < GraphQL::Schema
        query Types::Query
        use GraphQL::Schema::Visibility, preload: true
      end
    RUBY
    expect_correction(GraphQL::Modernize::Rules::VisibilityPlugin, before, after, config: config)

    conditional = <<~RUBY
      class AppSchema < GraphQL::Schema
        use GraphQL::Schema::Visibility if enabled
        query Types::Query
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, conditional, config: config)
    expect(offenses.map(&:safety)).to eq([:manual])
    expect(rewriter.rewrite).to eq(conditional)

    commented = before.sub("preload: true", "preload: true # keep")
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, commented, config: config)
    expect(offenses.map(&:safety)).to eq([:manual])
    expect(rewriter.rewrite).to eq(commented)
  end

  it "removes each obsolete pagination setting" do
    code = <<~RUBY
      GraphQL::Relay::ConnectionType.bidirectional_pagination = true
      GraphQL::Relay::ConnectionType.default_nodes_field = false
    RUBY
    first, first_rewriter = run_rule(GraphQL::Modernize::Rules::BidirectionalPagination, code)
    second, second_rewriter = run_rule(GraphQL::Modernize::Rules::DefaultNodesField, first_rewriter.rewrite)

    expect(first.map(&:rule_id)).to eq(["GQLM305"])
    expect(second.map(&:rule_id)).to eq(["GQLM306"])
    expect(second_rewriter.rewrite).to eq("")

    root_qualified = "::GraphQL::Relay::ConnectionType.default_nodes_field = true\n"
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::DefaultNodesField, root_qualified)
    expect(offenses.map(&:rule_id)).to eq(["GQLM306"])
    expect(rewriter.rewrite).to eq("")
  end

  it "does not break a conditional pagination setting" do
    code = <<~RUBY
      GraphQL::Relay::ConnectionType.bidirectional_pagination = true if enabled
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::BidirectionalPagination, code)

    expect(offenses.map(&:safety)).to eq([:manual])
    expect(rewriter.rewrite(validate: :parse)).to eq(code)
  end

  it "preserves pagination assignment results in nested expressions" do
    code = <<~RUBY
      class Configuration
        def self.apply
          GraphQL::Relay::ConnectionType.bidirectional_pagination = true
        end

        CALLBACK = lambda do
          GraphQL::Relay::ConnectionType.default_nodes_field = false
        end
      end

      RESULT = (
        GraphQL::Relay::ConnectionType.bidirectional_pagination = true
      )
    RUBY

    [GraphQL::Modernize::Rules::BidirectionalPagination,
     GraphQL::Modernize::Rules::DefaultNodesField].each do |rule|
      offenses, rewriter = run_rule(rule, code)
      expect(offenses).not_to be_empty
      expect(offenses.map(&:safety).uniq).to eq([:manual])
      expect(rewriter.rewrite(validate: :parse)).to eq(code)
    end
  end

  it "preserves pagination settings with trailing comments" do
    code = "GraphQL::Relay::ConnectionType.default_nodes_field = false # keep rationale\n"
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::DefaultNodesField, code)

    expect(offenses.map(&:safety)).to eq([:manual])
    expect(rewriter.rewrite(validate: :parse)).to eq(code)
  end

  it "does not remove a pagination setting whose value may have side effects" do
    code = <<~RUBY
      GraphQL::Relay::ConnectionType.bidirectional_pagination = compute_setting!
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::BidirectionalPagination, code)

    expect(offenses.map(&:safety)).to eq([:manual])
    expect(rewriter.rewrite(validate: :parse)).to eq(code)
  end

  it "does not remove same-named application setters" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
        self.bidirectional_pagination = true
        self.default_nodes_field = false
      end
      GraphQL::CustomConnection.bidirectional_pagination = true
    RUBY

    [GraphQL::Modernize::Rules::BidirectionalPagination,
     GraphQL::Modernize::Rules::DefaultNodesField].each do |rule|
      offenses, rewriter = run_rule(rule, code)
      expect(offenses).to be_empty
      expect(rewriter.rewrite).to eq(code)
    end
  end

  it "reports rescue_from only for projects older than GraphQL-Ruby 2.0" do
    code = "class AppSchema < GraphQL::Schema\n  rescue_from(KeyError) { \"Not found\" }\nend\n"
    counts = [nil, "1.13.0", "2.0.0", "2.6.17"].map do |version|
      config = GraphQL::Modernize::Config.new(from_version: version, target_version: "2.6.17")
      run_rule(GraphQL::Modernize::Rules::RescueFrom, code, config: config).first.length
    end

    expect(counts).to eq([1, 1, 0, 0])
  end

  it "accepts rescue_from handlers that end with raise" do
    counts = ["{ raise GraphQL::ExecutionError, 'x' }", "do |error|\n    log(error)\n    raise Failed\n  end",
              "{ 'x' }", "{ raise Failed if strict?\n 'x' }", "{ api.raise 'x' }", "{}", "{ raise if strict? }",
              "do\n    raise Failed\n  ensure\n    log\n  end"].map do |handler|
      code = "class AppSchema < GraphQL::Schema\n  rescue_from(StandardError) #{handler}\nend\n"
      run_rule(GraphQL::Modernize::Rules::RescueFrom, code).first.length
    end

    expect(counts).to eq([0, 0, 1, 1, 1, 1, 1, 1])
  end

  it "accepts default_max_page_size next to default_page_size" do
    counts = ["", "  default_page_size 25\n"].map do |setting|
      code = "class AppSchema < GraphQL::Schema\n  default_max_page_size 100\n#{setting}end\n"
      run_rule(GraphQL::Modernize::Rules::DefaultMaxPageSize, code).first.length
    end

    expect(counts).to eq([1, 0])
  end

  it "asks for an explicit complexity cost mode only on schemas without one" do
    code = <<~RUBY
      class OldSchema < GraphQL::Schema
      end
      class NewSchema < GraphQL::Schema
        complexity_cost_calculation_mode :future
      end
      class HookSchema < GraphQL::Schema
        class << self
          def complexity_cost_calculation_mode_for(context) = :future
        end
      end
      class UserType < Types::BaseObject
      end
    RUBY
    offenses, = run_rule(GraphQL::Modernize::Rules::ComplexityCostMode, code)

    expect(offenses.map { |offense| offense.location.slice[/\w+Schema/] }).to eq(["OldSchema"])
  end

  it "reports error_bubbling only where a schema turns it on" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
        error_bubbling true
        error_bubbling false
      end
      class UserType < Types::BaseObject
        error_bubbling true
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ErrorBubbling, code)

    expect(offenses.map { |offense| [offense.safety, offense.location.start_line] }).to eq([[:manual, 2]])
    expect(rewriter.rewrite).to eq(code)
  end

  it "reports connections that inherit from the class of GraphQL-Ruby" do
    code = <<~RUBY
      class UserConnection < GraphQL::Types::Relay::BaseConnection
      end
      class PostConnection < Types::BaseConnection
      end
    RUBY
    offenses, = run_rule(GraphQL::Modernize::Rules::DirectBaseConnection, code)

    expect(offenses.map { |offense| offense.location.start_line }).to eq([1])
  end

  it "recognizes method-based schema migration configurations" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
        def self.complexity_cost_calculation_mode_for(context) = :future
      end
    RUBY
    complexity, = run_rule(GraphQL::Modernize::Rules::ComplexityCostMode, code)

    expect(complexity).to be_empty
  end

  {
    EmptyUnionSelections: %w[GQLM310 empty_selections_on_union],
    ReturnTypeConflicts: %w[GQLM311 return_type_conflicts],
    FieldConflicts: %w[GQLM312 field_conflicts],
    VariableUsages: %w[GQLM313 variable_usages]
  }.each do |rule, (id, behavior)|
    it "asks for a policy for #{behavior} until the schema has the setting" do
      ids = ["", "  def self.legacy_invalid_#{behavior}(*) = nil\n",
             "  allow_legacy_invalid_#{behavior} false\n", "  allow_legacy_invalid_#{behavior}(true)\n"].map do |body|
        code = "class AppSchema < GraphQL::Schema\n#{body}end\n"
        run_rule(GraphQL::Modernize::Rules.const_get(rule), code).first.map(&:rule_id)
      end

      expect(ids).to eq([[id], [id], [], []])
    end
  end

  it "only reports type index access on known schemas" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
      end
      AppSchema.possible_types
      FakeSchema.references_to
    RUBY
    offenses, = run_rule(GraphQL::Modernize::Rules::TypeIndexKeys, code)

    expect(offenses.map(&:message)).to contain_exactly(/Return keys/)
    expect(offenses.first.location.slice).to eq("AppSchema.possible_types")
  end

  it "keeps modernize rules opt-in" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        field :name, String, null: true
        argument :id, ID, required: true
      end
    RUBY
    disabled = GraphQL::Modernize::Config.new
    enabled = GraphQL::Modernize::Config.new(
      rules: { "GQLM401" => { "enabled" => true }, "GQLM402" => { "enabled" => true } }
    )
    source = Astel::SourceFile.from_string(code, path: "example.rb")
    hierarchy = GraphQL::Modernize::ClassHierarchy.new.build([source])

    disabled_offenses, = GraphQL::Modernize::Runner.new(hierarchy: hierarchy, config: disabled).run(
      source,
      [GraphQL::Modernize::Rules::RedundantRequiredTrue, GraphQL::Modernize::Rules::RedundantNullTrue]
    )
    enabled_offenses, rewriter = GraphQL::Modernize::Runner.new(hierarchy: hierarchy, config: enabled).run(
      source,
      [GraphQL::Modernize::Rules::RedundantRequiredTrue, GraphQL::Modernize::Rules::RedundantNullTrue]
    )

    expect(disabled_offenses).to be_empty
    expect(enabled_offenses.map(&:rule_id)).to contain_exactly("GQLM401", "GQLM402")
    expect(rewriter.rewrite(validate: :parse)).not_to include("null: true", "required: true")
  end

  {
    "null: true" => ["RedundantNullTrue", "GraphQL::Schema::Field", "field :name, String"],
    "required: true" => ["RedundantRequiredTrue", "GraphQL::Schema::Argument", "argument :id, ID"]
  }.each do |option, (rule, base, definition)|
    it "keeps `#{option}` when a custom class may change the default" do
      name = option[/\w+/]
      config = GraphQL::Modernize::Config.new(
        rules: { "GQLM401" => { "enabled" => true }, "GQLM402" => { "enabled" => true } }
      )
      initializers = ["(*args, #{name}: false, **options) = super", "(*args, #{name}:, **options) = super",
                      "(**options) = super(**options.reverse_merge(#{name}: false))",
                      "(**options)\n    options[:#{name}] ||= false\n    super\n  end",
                      "(*args, **options) = super # #{name}", "(*args, #{name}: true, **options) = super",
                      "(**options)\n    options[:#{name}] = true if options[:open]\n    super\n  end"]
      results = initializers.map do |initializer|
        code = <<~RUBY
          class Custom < ::#{base}
          end
          class Special < Custom
            def initialize#{initializer}
          end
          class UserType < GraphQL::Schema::Object
            #{definition}, #{option}
          end
        RUBY
        offenses, rewriter = run_rule(GraphQL::Modernize::Rules.const_get(rule), code, config: config)
        [offenses.map(&:safety), rewriter.rewrite.include?("#{definition}, #{option}")]
      end

      expect(results).to eq(([[[:manual], true]] * 4) + ([[[:safe], false]] * 3))
    end
  end
end
