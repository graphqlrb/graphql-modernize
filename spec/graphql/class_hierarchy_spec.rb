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
    RUBY
    hierarchy = described_class.new.build([types])

    expect(hierarchy.resolve_kind("Admin::Users::Role")).to eq(:enum)
    expect(hierarchy.resolve_kind("Shop::Item")).to eq(:object)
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
