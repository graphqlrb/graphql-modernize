# frozen_string_literal: true

RSpec.describe GraphQL::Modernize::SuppressionIndex do
  let(:rule) { GraphQL::Modernize::Rules::PropertyOption }

  it "suppresses inline and range offenses" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        field :one, String, property: :one # graphql-modernize:disable GQLM106
        # graphql-modernize:disable GQLM106
        field :two, String, property: :two
        # graphql-modernize:enable GQLM106
        field :three, String, property: :three
      end
    RUBY
    offenses, rewriter = run_rule(rule, code)

    expect(offenses.map(&:rule_id)).to eq(["GQLM106"])
    expect(rewriter.rewrite).to include("property: :one", "property: :two", "method: :three")
  end

  it "requires a reason when configured and reports unused directives" do
    config = GraphQL::Modernize::Config.new(require_suppression_reason: true)
    code = <<~RUBY
      # graphql-modernize:disable-file GQLM106
      class UserType < Types::BaseObject
        field :name, String, property: :name
      end
      # graphql-modernize:disable GQLM105 -- no matching offense
    RUBY
    offenses, rewriter = run_rule(rule, code, config: config)

    expect(offenses.map(&:rule_id)).to contain_exactly("GQLM106", "GQLM000")
    expect(rewriter.rewrite).to include("method: :name")
  end

  it "keeps inline suppression on its own line" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        field :one, String, property: :one # graphql-modernize:disable GQLM106
        field :two, String, property: :two
      end
    RUBY
    offenses, rewriter = run_rule(rule, code)

    expect(offenses.map(&:rule_id)).to eq(["GQLM106"])
    expect(rewriter.rewrite).to include("property: :one", "method: :two")
  end

  def findings(code, reason: false)
    config = GraphQL::Modernize::Config.new(require_suppression_reason: reason)
    run_rule(rule, code, config: config).first.map { |offense| [offense.rule_id, offense.location.start_line] }
  end

  it "suppresses a whole file only from above the first statement" do
    code = "class UserType < Types::BaseObject\n  field :name, String, property: :name\nend\n"

    expect(findings("# graphql-modernize:disable-file GQLM106\n#{code}")).to eq([])
    expect(findings("# graphql-modernize:disable-file -- generated\n#{code}")).to eq([])
    expect(findings("#{code}# graphql-modernize:disable-file GQLM106\n")).to eq([["GQLM106", 2], ["GQLM000", 4]])
  end

  it "suppresses only what a valid directive names" do
    {
      "disable GQLM106" => [], "disable" => [], "disable -- every rule" => [], "disable GQLM105, GQLM106" => [],
      "disable GQLM105" => [["GQLM106", 2], ["GQLM000", 2]], "disable GQLM106 typo" => [["GQLM106", 2], ["GQLM000", 2]],
      "enable GQLM106" => [["GQLM106", 2], ["GQLM000", 2]]
    }.each do |directive, expected|
      code = <<~RUBY
        class UserType < Types::BaseObject
          field :name, String, property: :name # graphql-modernize:#{directive}
        end
      RUBY
      expect([directive, findings(code)]).to eq([directive, expected])
    end
  end

  it "accepts dashes in a required reason" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        field :name, String, property: :name # graphql-modernize:disable GQLM106 ---- see --help
      end
    RUBY

    expect(findings(code, reason: true)).to eq([])
  end

  it "reports the directive in a range that has no effect" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        # graphql-modernize:disable GQLM106
        field :name, String, property: :name
        # graphql-modernize:disable GQLM106
        # graphql-modernize:enable GQLM106
      end
    RUBY

    expect(findings(code)).to eq([["GQLM000", 4]])
  end

  it "rejects an empty required reason" do
    config = GraphQL::Modernize::Config.new(require_suppression_reason: true)
    code = <<~RUBY
      # graphql-modernize:disable-file GQLM106 --
      class UserType < Types::BaseObject
        field :name, String, property: :name
      end
    RUBY
    offenses, rewriter = run_rule(rule, code, config: config)

    expect(offenses.map(&:rule_id)).to eq(["GQLM106"])
    expect(rewriter.rewrite).to include("method: :name")
  end

  it "does not require a reason on enable directives" do
    config = GraphQL::Modernize::Config.new(require_suppression_reason: true)
    code = <<~RUBY
      class UserType < Types::BaseObject
        # graphql-modernize:disable GQLM106 -- legacy field
        field :one, String, property: :one
        # graphql-modernize:enable GQLM106
        field :two, String, property: :two
      end
    RUBY
    offenses, rewriter = run_rule(rule, code, config: config)

    expect(offenses.map(&:rule_id)).to eq(["GQLM106"])
    expect(rewriter.rewrite).to include("property: :one", "method: :two")
  end

  it "does not turn an invalid rule name into a wildcard suppression" do
    code = <<~RUBY
      class UserType < Types::BaseObject
        field :name, String, property: :name # graphql-modernize:disable gqlm106
      end
    RUBY
    offenses, rewriter = run_rule(rule, code)

    expect(offenses.map(&:rule_id)).to contain_exactly("GQLM106", "GQLM000")
    expect(rewriter.rewrite).to include("method: :name")
  end
end
