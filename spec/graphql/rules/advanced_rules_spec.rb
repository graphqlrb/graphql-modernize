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

  it "leaves unsafe migrations unapplied by default" do
    {
      FunctionSuperclass: "class FindUser < GraphQL::Function\nend\n",
      RelayMutationSuperclass: "class UpdateUser < GraphQL::Relay::Mutation\nend\n",
      ResolveFieldOption: "class UserType < Types::BaseObject\n  " \
                          "field :name, String, resolve: ->(obj, _args, _ctx) { obj.name }\nend\n"
    }.each do |rule, code|
      offenses, rewriter = run_rule(GraphQL::Modernize::Rules.const_get(rule), code)
      expect(offenses.map { |offense| [offense.safety, offense.corrected?] }).to eq([[:unsafe, false]])
      expect(rewriter.rewrite).to eq(code)
    end
  end

  it "ignores code that only looks like something to migrate" do
    schema = "class AppSchema < GraphQL::Schema\n  %s\nend\n"
    form = "class Form\n  %s\nend\n"
    {
      DefineDsl: ["Factory.define(:user)\n"],
      QueryArgumentsConstant: ["Command::Arguments.new\n"],
      RemovedFieldOptions: [format(form, "field :name, String, field: nil")],
      RelayMutationSuperclass: ["class Create < Types::BaseMutation\nend\n"],
      RelayConnectionType: ["Registry.create_type(User)\n"],
      RelayNodeField: ["Legacy::NodeField\nGraphQL::Types::Relay::Node\nform.field\nGraphQL::Relay::Node.name\n"],
      LoadApplicationObjectFailedError: ["rescue_from Legacy::LoadApplicationObjectFailedError\n"],
      RedundantRequiredTrue: [format(form, "argument :id, ID, required: true"),
                              "class Input < Types::BaseInputObject\n  argument :id, ID, required: false\n  " \
                              "argument :name, ID, required: false, required: nil\nend\n"],
      RedundantNullTrue: [format(form, "field :id, ID, null: true"),
                          "class UserType < Types::BaseObject\n  field :id, ID, null: false\n  " \
                          "field :name, ID, null: false, null: nil\nend\n"],
      ConnectionsPlugin: [format(schema, "use GraphQL::Batch")],
      TypeIndexKeys: [format(schema, "types.possible_types"), format(form, "self.possible_types"),
                      "#{format(schema, 'query Query')}AppSchema.execute(query)\n"],
      RescueFrom: [format(form, "rescue_from(KeyError) { 'x' }")],
      DefaultMaxPageSize: [format(form, "default_max_page_size 10")],
      FieldConflicts: [format(form, "field :name")],
      VisibilityPlugin: [format(form, "use GraphQL::Schema::Visibility\n  query Query"),
                         "class Form\n  def self.visible?(_) = true\nend\n#{format(schema, 'query Query')}",
                         format(schema, "use GraphQL::Schema::Warden\n  query Query"),
                         format(schema, "use GraphQL::Schema::Visibility\n  query Query if enabled"),
                         format(schema, "use GraphQL::Schema::Visibility\n  max_depth 5")]
    }.each do |name, codes|
      rule = GraphQL::Modernize::Rules.const_get(name)
      config = GraphQL::Modernize::Config.new(apply_unsafe: true, rules: { rule.metadata.id => { "enabled" => true } })
      codes.each do |code|
        offenses, rewriter = run_rule(rule, code, config: config)
        expect([name, offenses.map(&:message), rewriter.rewrite]).to eq([name, [], code])
      end
    end
  end

  it "keeps a function when only an unrelated class defines its methods" do
    code = "class FindUser < GraphQL::Function\nend\nclass Job\n  def call = true\nend\n"
    offenses, = run_rule(GraphQL::Modernize::Rules::FunctionSuperclass, code)

    expect(offenses.map(&:safety)).to eq([:unsafe])
  end

  it "reports a shared Relay node field that is not alone in `add_field`" do
    code = <<~RUBY
      class QueryType < Types::BaseObject
        other.add_field(GraphQL::Types::Relay::NodeField)
        register(GraphQL::Types::Relay::NodeField)
        add_field(GraphQL::Types::Relay::NodeField) { |field| field }
        add_field(GraphQL::Types::Relay::NodeField, owner: self)
      end
    RUBY
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::RelayNodeField, code, config: config)

    expect(offenses.map(&:safety)).to eq(%i[manual] * 4)
    expect(rewriter.rewrite).to eq(code)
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

  it "converts resolve lambdas that leave parameters unused or call other methods" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    before = <<~RUBY
      module Named
        include GraphQL::Schema::Interface
        field :viewer, String, resolve: ->(_, _, ctx) { ctx[:viewer] }
        field :size, String, resolve: ->(obj, args, _ctx) { obj.public_send(:size, 1) + obj.count(:all) + args[:size] }
        def helper = true
      end
    RUBY
    after = <<~RUBY
      module Named
        include GraphQL::Schema::Interface
        field :viewer, String
        field :size, String
        def helper = true

        def viewer(**)
          context[:viewer]
        end

        def size(**args)
          object.public_send(:size, 1) + object.count(:all) + args[:size]
        end
      end
    RUBY

    expect_correction(GraphQL::Modernize::Rules::ResolveFieldOption, before, after, config: config)
  end

  it "converts only one of two fields with the same name" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    code = <<~RUBY
      class UserType < Types::BaseObject
        field :name, String, resolve: ->(obj, _args, _ctx) { obj.first }
        field :name, String, resolve: ->(obj, _args, _ctx) { obj.last }
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, code, config: config)

    expect(offenses.map(&:message))
      .to eq(["Move `resolve:` to the `name` method", "`name` already exists; migrate manually"])
    expect(rewriter.rewrite(validate: :parse).scan("def name").length).to eq(1)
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
      "resolve: ->(obj, args, ctx) { ctx = ctx.dup; obj.label(ctx) }",
      "resolve: ->(_args, _args, ctx) { _args[:id] }",
      "resolve: ->(obj, _args, _args) { _args[:id] }",
      "method: :title, resolve: ->(obj, args, ctx) { obj.name }",
      "resolve: ->(obj, args, ctx) { obj.name }, resolver_method: :title",
      "hash_key: :title, resolve: ->(obj, args, ctx) { obj.name }",
      "resolve: ->(obj, args, ctx) { super() }",
      "resolve: ->(obj, args, ctx) { next obj.name }",
      "resolve: ->(obj, args, ctx) {\n      # keep this comment\n      obj.name\n    }",
      "resolve: ->(obj, args, ctx) { obj.label(<<~TEXT) }\n    text\n  TEXT"
    ]
    detected.each do |option|
      code = "class UserType < Types::BaseObject\n  field :name, String, #{option}\nend\n"
      offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, code)
      expect(offenses.map(&:rule_id)).to eq(["GQLM102"])
      expect(offenses.first.safety).to eq(:manual)
      expect(rewriter.rewrite).to eq(code)
    end

    outer = "class UserType < Types::BaseObject\n  prefix = 'x'\n  " \
            "field :name, String, resolve: ->(obj, _args, _ctx) { prefix + obj.name }\nend\n"
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, outer)
    expect(offenses.map(&:safety)).to eq([:manual])
    expect(rewriter.rewrite).to eq(outer)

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
        field :cached, String, resolve: ->(obj, _args, _ctx) { obj.cached }
        private memoize def cached = object.cached
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, code, config: config)

    expect(offenses.map(&:safety)).to eq(%i[manual] * 6)
    expect(rewriter.rewrite).to eq(code)
  end

  it "converts fields of the same name in each type of a file" do
    config = GraphQL::Modernize::Config.new(apply_unsafe: true)
    before = %w[User Team].map do |name|
      "class #{name} < Types::BaseObject\n  field :name, String, resolve: ->(obj, _a, _c) { obj.name }\nend\n"
    end.join
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ResolveFieldOption, before, config: config)

    expect(offenses).to all(be_corrected)
    expect(rewriter.rewrite).to eq(%w[User Team].map { |name| <<~RUBY }.join)
      class #{name} < Types::BaseObject
        field :name, String

        def name(**)
          object.name
        end
      end
    RUBY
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
      expect(result.files.flat_map(&:offenses).map(&:message))
        .to eq(["visible? (#{type}:2) requires a Visibility plugin"])
    end
  end

  it "adds Visibility next to other plugins with the configured migration errors" do
    code = "class UserType < Types::BaseObject\n  def self.visible?(_ctx) = true\nend\n" \
           "class AppSchema < GraphQL::Schema\n  use GraphQL::Batch\nend\n"
    config = GraphQL::Modernize::Config.new(apply_unsafe: true, rules: { "GQLM307" => { "migration_errors" => false } })
    _offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, code, config: config)

    expect(rewriter.rewrite(validate: :parse))
      .to end_with("  use GraphQL::Batch\n  use GraphQL::Schema::Visibility, migration_errors: false\nend\n")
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

  it "does not take a plugin in a method body for the configuration of the schema" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        def self.visible?(_context) = true
      end

      class AppSchema < GraphQL::Schema
        def self.install = use(GraphQL::Schema::Visibility)
      end
    RUBY
    offenses, = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, code)

    expect(offenses.map { |offense| offense.location.start_line }).to eq([5])
  end

  it "keeps the indentation of a plugin call that it moves" do
    form = "class AppSchema < GraphQL::Schema\n%s\nend\n"
    plugin = "  use GraphQL::Schema::Visibility,\n      preload: true"
    _offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin,
                                   format(form, "#{plugin}\n  query Query"),
                                   config: GraphQL::Modernize::Config.new(apply_unsafe: true))

    expect(rewriter.rewrite).to eq(format(form, "  query Query\n#{plugin}"))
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
        use GraphQL::Batch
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

    ["use GraphQL::Schema::Visibility, preload: true # keep", "setup; use GraphQL::Schema::Visibility, preload: true",
     "use(GraphQL::Schema::Visibility) { setup }"].each do |plugin|
      code = before.sub("use GraphQL::Schema::Visibility, preload: true", plugin)
      offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, code, config: config)
      expect(offenses.map { |offense| [offense.safety, offense.message] })
        .to eq([[:manual, "Move `use GraphQL::Schema::Visibility` after root type configuration"]])
      expect(rewriter.rewrite).to eq(code)
    end

    multiline = before.sub("use GraphQL::Schema::Visibility, preload: true", "use(\nGraphQL::Schema::Visibility\n)")
    _offenses, rewriter = run_rule(GraphQL::Modernize::Rules::VisibilityPlugin, multiline, config: config)
    expect(rewriter.rewrite(validate: :parse).lines.map(&:strip))
      .to eq(["class AppSchema < GraphQL::Schema", "query Types::Query",
              "use(", "GraphQL::Schema::Visibility", ")", "end"])
  end

  it "removes each obsolete pagination setting" do
    code = <<~RUBY
      GraphQL::Relay::ConnectionType.bidirectional_pagination = true
      GraphQL::Relay::ConnectionType.default_nodes_field = false
    RUBY
    first, first_rewriter = run_rule(GraphQL::Modernize::Rules::BidirectionalPagination, code)
    second, second_rewriter = run_rule(GraphQL::Modernize::Rules::DefaultNodesField, first_rewriter.rewrite)

    expect(first.map(&:message)).to eq(["Remove the obsolete `bidirectional_pagination` setting"])
    expect(second.map(&:message)).to eq(["Remove the obsolete `default_nodes_field` setting"])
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

  it "reports error_bubbling only where a schema sets it" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
        error_bubbling true
        error_bubbling false
        error_bubbling
        error_bubbling setting
      end
      class UserType < Types::BaseObject
        error_bubbling true
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::ErrorBubbling, code)

    expect(offenses.map { |offense| [offense.safety, offense.location.start_line] }).to eq([[:manual, 2], [:manual, 3]])
    expect(offenses.map(&:message)).to match([/without a replacement/, /is the default/])
    expect(rewriter.rewrite).to eq(code)
  end

  it "replaces tracing plugins with their trace modules" do
    before = <<~RUBY
      class AppSchema < GraphQL::Schema
        use GraphQL::Tracing::DataDogTracing, service: "api" # APM
        use(::GraphQL::Tracing::AppOpticsTracing) if apm?
      end
    RUBY
    after = <<~RUBY
      class AppSchema < GraphQL::Schema
        trace_with GraphQL::Tracing::DataDogTrace, service: "api" # APM
        trace_with(::GraphQL::Tracing::AppOpticsTrace) if apm?
      end
    RUBY
    expect_correction(GraphQL::Modernize::Rules::TracingPlugins, before, after)
  end

  it "leaves other tracing plugins alone" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
        use GraphQL::Tracing::ScoutTracing, legacy_tracing: true
        use GraphQL::Tracing::ScoutTracing, **options
        use GraphQL::Tracing::ScoutTracingX
        use GraphQL::Tracing::NotificationsTracing
        use App::GraphQL::Tracing::ScoutTracing
        use
      end
      class UserType < Types::BaseObject
        use GraphQL::Tracing::ScoutTracing
      end
    RUBY
    offenses, rewriter = run_rule(GraphQL::Modernize::Rules::TracingPlugins, code)

    expect(offenses.map { |offense| [offense.safety, offense.location.start_line] }).to eq([[:manual, 2], [:manual, 3]])
    expect(offenses.first.message).to include("`trace_with GraphQL::Tracing::ScoutTrace`")
    expect(rewriter.rewrite).to eq(code)
  end

  it "reports deprecated calls that configure a schema" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
        tracer AppTracer
        instrument :query, Timer.new
        mutation_execution_strategy GraphQL::Execution::Interpreter
        query_execution_strategy
        def self.report = instrument(:query, Timer.new)
      end
      AppSchema.instrument(:multiplex, Timer.new)
      AppSchema.subscription_execution_strategy(Custom)
      AppSchema.query_execution_strategy.new
      ActiveSupport::Notifications.instrument("event") { tracer(1) }
      class UserType < Types::BaseObject
        tracer AppTracer
        query_execution_strategy Custom
      end
    RUBY
    rules = GraphQL::Modernize::Rules
    found = [rules::LegacyTracers, rules::ExecutionStrategies].map do |rule|
      run_rule(rule, code).first.map { |offense| [offense.location.start_line, offense.message[/`\w+` is deprecated/]] }
    end

    expect(found).to eq([[[2, "`tracer` is deprecated"], [3, "`instrument` is deprecated"],
                          [8, "`instrument` is deprecated"]],
                         [[4, "`mutation_execution_strategy` is deprecated"],
                          [9, "`subscription_execution_strategy` is deprecated"]]])
  end

  it "reports the nonblocking option of Dataloader" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
        use GraphQL::Dataloader, nonblocking: true
        use ::GraphQL::Dataloader, fiber_limit: 5, nonblocking: async?
        use GraphQL::Dataloader, nonblocking: false
        use GraphQL::Dataloader, fiber_limit: 5
        use GraphQL::Dataloader::AsyncDataloader, nonblocking: true
      end
      class UserType < Types::BaseObject
        use GraphQL::Dataloader, nonblocking: true
      end
    RUBY
    offenses, = run_rule(GraphQL::Modernize::Rules::NonblockingDataloader, code)

    expect(offenses.map { |offense| [offense.safety, offense.location.start_line] }).to eq([[:manual, 2], [:manual, 3]])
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
             "  query Types::Query\n", "  allow_legacy_invalid_#{behavior} false\n",
             "  allow_legacy_invalid_#{behavior}(true)\n"].map do |body|
        code = "class AppSchema < GraphQL::Schema\n#{body}end\n"
        run_rule(GraphQL::Modernize::Rules.const_get(rule), code).first.map(&:rule_id)
      end

      expect(ids).to eq([[id], [id], [id], [], []])
    end
  end

  it "only reports type index access on known schemas" do
    code = <<~RUBY
      class AppSchema < GraphQL::Schema
        self.references_to
      end
      AppSchema.possible_types
      FakeSchema.references_to
    RUBY
    offenses, = run_rule(GraphQL::Modernize::Rules::TypeIndexKeys, code)

    expect(offenses.map(&:message)).to all(match(/Return keys/))
    expect(offenses.map { |offense| offense.location.slice }).to eq(["self.references_to", "AppSchema.possible_types"])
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
                      "(**options)\n    options[:#{name}] = false\n    super\n  end",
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

      expect(results).to eq(([[[:manual], true]] * 5) + ([[[:safe], false]] * 3))
    end
  end
end
