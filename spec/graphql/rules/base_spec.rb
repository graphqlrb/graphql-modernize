# frozen_string_literal: true

RSpec.describe GraphQL::Modernize::Rules::Base do
  it "corrects safe offenses, and unsafe ones on request" do
    rule = Class.new(described_class) do
      rule id: "GQLM995", safety: :safe, summary: "test safety levels"
      node_pattern :call_node, "(call_node receiver: nil)"

      def on_match(node, _captures)
        add_offense(node.location, message: "rename", safety: node.name) { |rw| rw.replace(node.location, "done") }
      end
    end
    corrected = [false, true].map do |unsafe|
      config = GraphQL::Modernize::Config.new(apply_unsafe: unsafe)
      run_rule(rule, "safe()\nunsafe()\nmanual()\n", config: config).last.rewrite
    end

    expect(corrected).to eq(["done\nunsafe()\nmanual()\n", "done\ndone\nmanual()\n"])
  end

  it "matches a pattern only on its own type of node" do
    rule = Class.new(described_class) do
      rule id: "GQLM991", safety: :manual, summary: "test node types"
      node_pattern :class_node, "_"
      node_pattern :call_node, "_", handler: :on_call

      def on_match(node, _captures) = add_offense(node.location, message: "class")
      def on_call(node, _captures) = add_offense(node.location, message: "call")
    end

    expect(run_rule(rule, "class Type\n  field\nend\n").first.map(&:message)).to eq(%w[class call])
  end

  it "refuses rules with invalid or duplicate metadata" do
    {
      { id: "GQLM106", safety: :safe } => "duplicate rule id: GQLM106",
      { id: "GQL106", safety: :safe } => "invalid rule id: GQL106",
      { id: "GQLM990", safety: :risky } => "invalid safety: risky"
    }.each do |metadata, message|
      expect { Class.new(described_class) { rule(**metadata, summary: "test") } }.to raise_error(ArgumentError, message)
    end
  end
end
