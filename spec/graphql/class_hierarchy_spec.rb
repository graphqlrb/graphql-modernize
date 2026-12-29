# frozen_string_literal: true

RSpec.describe GraphQL::Modernize::ClassHierarchy do
  def source(code, path: "types.rb")
    Astel::SourceFile.from_string(code, path: path)
  end

  it "resolves direct, indirect, compact, nested, interface, and configured classes" do
    types = source(<<~RUBY)
      module Types
        class BaseObject < GraphQL::Schema::Object
        end

        class UserType < BaseObject
          class Metadata < GraphQL::Schema::Object
          end
        end

        module Named
          include GraphQL::Schema::Interface
        end
      end

      class Types::Input < Types::BaseInputObject
      end

      class ExternalType < ApplicationObjectType
      end
    RUBY
    hierarchy = described_class.new(base_classes: { object: ["ApplicationObjectType"] }).build([types])

    expect(hierarchy.resolve_kind("Types::BaseObject")).to eq(:object)
    expect(hierarchy.resolve_kind("Types::UserType")).to eq(:object)
    expect(hierarchy.resolve_kind("Types::UserType::Metadata")).to eq(:object)
    expect(hierarchy.resolve_kind("Types::Input")).to eq(:input_object)
    expect(hierarchy.resolve_kind("Types::Named")).to eq(:interface)
    expect(hierarchy.resolve_kind("ExternalType")).to eq(:object)
    expect(hierarchy.resolve_kind("Unknown")).to be_nil
  end

  it "looks up a superclass from the innermost namespace, as Ruby does" do
    hierarchy = described_class.new.build([source(<<~RUBY)])
      class Schema < GraphQL::Schema
      end
      class Base < GraphQL::Schema::Object
      end
      module Admin
        class Schema < Schema
        end
        class Base < GraphQL::Schema::Enum
        end
        module Types
          class Base < GraphQL::Schema::Union
          end
        end
        class Role < Types::Base
        end
        class Status < Base
        end
        class User < ::Base
        end
      end
    RUBY

    expect(%w[Schema Role Status User].map { |name| hierarchy.resolve_kind("Admin::#{name}") })
      .to eq(%i[schema union enum object])
  end

  it "resolves custom base suffixes and inherits schema metadata" do
    types = source(<<~RUBY)
      class DatabaseObject
      end

      class ApplicationBaseObject
      end

      class BaseSchema < GraphQL::Schema
        use GraphQL::Schema::Visibility
        def inherited_resolver = true
      end

      class AppSchema < BaseSchema
        def helper
          use GraphQL::Schema::Warden
        end
      end
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.resolve_kind("DatabaseObject")).to be_nil
    expect(hierarchy.resolve_kind("ApplicationBaseObject")).to eq(:object)
    expect(hierarchy.visibility_plugin?("AppSchema")).to be(true)
    expect(hierarchy.method_defined?("AppSchema", :inherited_resolver)).to be(true)
    expect(hierarchy.class_method_defined?("AppSchema", :inherited_resolver)).to be(false)
  end

  it "does not take a class that includes the interface module for an interface" do
    hierarchy = described_class.new.build([source("class Helper\n  include GraphQL::Schema::Interface\nend\n")])

    expect(hierarchy.resolve_kind("Helper")).to be_nil
  end

  it "takes a module that includes an interface for an interface, in any order and depth" do
    files = [<<~RUBY, <<~RUBY, <<~RUBY]
      module Types::Deep
        include Comparable, Named
      end
      class Types::User < Types::BaseObject
        include Types::Named
      end
      class Plain
        include Types::Named
      end
    RUBY
      module Types
        module Named
          include Types::Helper
          include Interface
          def title = 1
        end
      end
      module Unseen
        include Other::BaseInterface
      end
    RUBY
      module Types::Interface
        include ::GraphQL::Schema::Interface
      end
      module Types::Helper
        include Comparable
      end
      module One
        include Two
      end
      module Two
        include One
      end
    RUBY
    hierarchy = described_class.new.build(files.map { |code| source(code) })

    interfaces = %w[Types::Deep Types::Named Types::Interface Unseen]
    expect(interfaces.map { |name| hierarchy.resolve_kind(name) }).to all(eq(:interface))
    expect(%w[Types::Helper One Two Plain].map { |name| hierarchy.resolve_kind(name) }).to all(be_nil)
    expect(hierarchy.resolve_kind("Types::User")).to eq(:object)
    expect(hierarchy.method_defined?("Types::Deep", :title)).to be(true)
  end

  it "knows the connection and edge classes of GraphQL-Ruby" do
    names = %w[GraphQL::Types::Relay::BaseConnection GraphQL::Types::Relay::BaseEdge]
    code = names.each_with_index.map { |name, index| "class C#{index} < #{name}\nend\n" }.join
    hierarchy = described_class.new.build([source(code)])

    expect([hierarchy.resolve_kind("C0"), hierarchy.resolve_kind("C1")]).to eq(%i[object object])
  end

  it "finds methods that macros define under their first name" do
    types = source(<<~RUBY)
      class UserType < Types::BaseObject
        alias_method :nickname, :first_alias
        define_method(:title, :first_title) { "x" }
        define_singleton_method(:setup) { true }
        attr_reader :conditional if enabled
        def other.foreign = true
      end
    RUBY
    hierarchy = described_class.new.build([types])
    names = %i[nickname first_alias title first_title setup conditional foreign]

    expect(names.select { |name| hierarchy.method_defined?("UserType", name) }).to eq(%i[nickname title])
    expect(names.select { |name| hierarchy.class_method_defined?("UserType", name) }).to eq([:setup])
  end

  it "ignores methods of the main object" do
    types = source("class << self\n  def helper = true\n  alias other helper\nend\n")

    expect(described_class.new.build([types]).method_defined?("Object", :helper)).to be(false)
  end

  it "ends on classes that inherit from each other" do
    hierarchy = described_class.new.build([source("class A < B\nend\nclass B < A\n  def name = 1\nend\n")])

    expect(hierarchy.resolve_kind("A")).to be_nil
    expect(hierarchy.method_defined?("A", :name)).to be(true)
    expect(hierarchy.method_defined?("A", :other)).to be(false)
  end

  it "does not treat DSL-shaped calls inside methods as schema configuration" do
    types = source(<<~RUBY)
      class AppSchema < GraphQL::Schema
        def helper
          use GraphQL::Schema::Visibility
        end

        def other.complexity_cost_calculation_mode_for(context) = :future
      end


      module DeferredInterface
        def self.install
          include GraphQL::Schema::Interface
        end
      end
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.visibility_plugin?("AppSchema")).to be(false)
    expect(hierarchy.class_method_defined?("AppSchema", :complexity_cost_calculation_mode_for)).to be(false)
    expect(hierarchy.resolve_kind("DeferredInterface")).to be_nil
  end

  it "does not treat receiver calls as schema configuration" do
    types = source(<<~RUBY)
      class AppSchema < GraphQL::Schema
        helper.use GraphQL::Schema::Visibility
        helper.query Types::Query
        helper.complexity_cost_calculation_mode :legacy
      end
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.visibility_plugin?("AppSchema")).to be(false)
    expect(hierarchy.calls_for("AppSchema").map(&:name)).not_to include(
      :use, :query, :complexity_cost_calculation_mode
    )
  end

  it "does not treat conditional calls as guaranteed schema configuration" do
    types = source(<<~RUBY)
      class AppSchema < GraphQL::Schema
        use GraphQL::Schema::Visibility if enabled
        query Types::Query if enabled
        complexity_cost_calculation_mode :legacy if enabled
        if enabled
          def self.complexity_cost_calculation_mode_for(_context) = :legacy
        end
        public def self.complexity_cost_calculation_mode_for(_context) = :legacy if enabled
      end
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.visibility_plugin?("AppSchema")).to be(false)
    expect(hierarchy.visibility_plugin_ambiguous?("AppSchema")).to be(true)
    expect(hierarchy.calls_for("AppSchema").map(&:direct).uniq).to eq([false])
    expect(hierarchy.class_method_defined?("AppSchema", :complexity_cost_calculation_mode_for)).to be(false)
  end

  it "only indexes class-level visibility hooks" do
    types = source(<<~RUBY)
      class UserType < Types::BaseObject
        def visible?(_context) = true

        def installer
          def self.visible?(_context) = true
        end

        if enabled
          def self.visible?(_context) = true
        end
      end
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.visible_definitions).to be_empty
  end

  it "finds what `class << self` defines, unless it is in a block or another class" do
    types = source(<<~RUBY)
      class AppSchema < GraphQL::Schema
        class << self
          def configured = true
          attr_accessor :setting
          alias copied configured
          class Nested
            def nested = true
          end
        end
        class << Other
          def foreign = true
        end
        setup { complexity_cost_calculation_mode :future }
        SETUP = -> { complexity_cost_calculation_mode :future }
        def instance = true
      end
    RUBY
    hierarchy = described_class.new.build([types])
    names = %i[configured setting copied nested foreign instance]
    class_methods = names.select { |name| hierarchy.class_method_defined?("AppSchema", name) }

    expect(class_methods).to eq(%i[configured setting copied])
    expect(names.select { |name| hierarchy.method_defined?("AppSchema", name) }).to eq([:instance])
    expect(hierarchy.calls_for("AppSchema").map(&:name)).not_to include(:complexity_cost_calculation_mode)
  end

  it "looks up a superclass in the enclosing modules before the top level" do
    types = source(<<~RUBY)
      class Base < GraphQL::Schema::Object
      end
      module Admin
        class Base < GraphQL::Schema::Enum
        end
        module Users
          class Role < Base
          end
        end
      end
      module Shop
        class Item < Base
        end
      end
      module Admin
        class Status < Base
        end
      end
      module Types
        class BaseObject < GraphQL::Schema::Object
          def inherited = true
        end
        class User < Types::BaseObject
        end
      end
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.resolve_kind("Admin::Users::Role")).to eq(:enum)
    expect(hierarchy.resolve_kind("Shop::Item")).to eq(:object)
    expect(hierarchy.resolve_kind("Admin::Status")).to eq(:enum)
    expect(hierarchy.method_defined?("Types::User", :inherited)).to be(true)
  end

  it "selects only the highest project schema for Visibility insertion" do
    types = source(<<~RUBY)
      class BaseSchema < GraphQL::Schema
      end

      class AppSchema < BaseSchema
      end
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.visibility_plugin_target?("BaseSchema")).to be(true)
    expect(hierarchy.visibility_plugin_target?("AppSchema")).to be(false)
  end

  it "recognizes root-qualified Visibility configuration" do
    types = source(<<~RUBY)
      class AppSchema < ::GraphQL::Schema
        use ::GraphQL::Schema::Visibility
      end
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.visibility_plugin?("AppSchema")).to be(true)
  end
end
