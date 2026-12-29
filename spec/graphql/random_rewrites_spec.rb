# frozen_string_literal: true

require "tmpdir"

RSpec.describe GraphQL::Modernize::Application do
  ids = %w[GQLM105 GQLM106 GQLM107 GQLM401 GQLM402]

  def rewrite(path, source, ids)
    File.write(path, source)
    rules = GraphQL::Modernize::RuleRegistry.all.select { |rule| ids.include?(rule.metadata.id) }
    config = GraphQL::Modernize::Config.new(root: File.dirname(path))
    described_class.new(config: config, rules: rules, jobs: 1, explicit_rule_ids: ids).run([path]).files.first
  end

  {
    "a comment after the option" => [<<~OLD, <<~NEW],
      field :a, String, null: true, # why
        description: "x"
    OLD
      field :a, String, # why
        description: "x"
    NEW
    "a comment before the next option" => [<<~OLD, <<~NEW],
      field :a, String,
        null: true,
        # why
        description: "x"
    OLD
      field :a, String,
        # why
        description: "x"
    NEW
    "a comment before the last option" => [<<~OLD, <<~NEW],
      field :a, String, # why
        null: true do
      end
    OLD
      field :a, String do # why
      end
    NEW
    "a heredoc on the line of the option" => [<<~OLD, <<~NEW],
      field :a, String, <<~TEXT, \tnull: true,
        a, b
      TEXT
        connection: false
    OLD
      field :a, String, <<~TEXT,
        a, b
      TEXT
        connection: false
    NEW
    "a heredoc before the option" => [<<~OLD, <<~NEW],
      field(:a, String, <<~TEXT,
        a, b
      TEXT
        null: true) do
      end
      field :b, String
    OLD
      field(:a, String, <<~TEXT) do
        a, b
      TEXT
      end
      field :b, String
    NEW
    "a block argument after the option" => [<<~OLD, <<~NEW],
      field :a, String, <<~TEXT,
        a, b
      TEXT
        null: true, &BLOCK
    OLD
      field :a, String, <<~TEXT,
        a, b
      TEXT
        &BLOCK
    NEW
    "nothing else" => ["field function: nil, field: nil\n", "field\n"]
  }.each do |layout, (old, new)|
    it "removes an option in a call with #{layout}" do
      Dir.mktmpdir do |root|
        wrap = ->(body) { "class Type < Types::BaseObject\n#{body.gsub(/^(?=.)/, '  ')}end\n" }
        expect(rewrite(File.join(root, "type.rb"), wrap.call(old), ids).rewritten).to eq(wrap.call(new))
      end
    end
  end

  it "keeps the meaning and the comments of calls in any layout" do
    Dir.mktmpdir do |root|
      path = File.join(root, "type.rb")
      200.times do |seed|
        body = RandomFields.new(seed).to_s
        old = "class Type < Types::BaseObject\n#{body}\nend\n"
        result = rewrite(path, old, ids)
        new = result.rewritten
        aggregate_failures("seed #{seed}:\n#{old}\n#{new}") do
          expect(result.offenses).to all(be_corrected)
          expect(RandomFields::Calls.of(new.lines[1..-2].join)).to eq(RandomFields::Calls.of(body))
          expect(new.scan(/# c\d+/).sort).to eq(old.scan(/# c\d+/).sort)
          expect(rewrite(path, new, ids).rewritten).to eq(new)
        end
      end
    end
  end
end
