# frozen_string_literal: true

RSpec.describe GraphQL::Modernize::Reporter do
  def file_result(path, code)
    source = Astel::SourceFile.from_string(code, path: path)
    hierarchy = GraphQL::Modernize::ClassHierarchy.new.build([source])
    rules = [GraphQL::Modernize::Rules::PropertyOption] * 2
    offenses, rewriter = GraphQL::Modernize::Runner.new(hierarchy: hierarchy).run(source, rules)
    GraphQL::Modernize::Application::FileResult.new(source_file: source, rewritten: rewriter.rewrite,
                                                    offenses: offenses)
  end

  def result(files, parse_errors: [])
    GraphQL::Modernize::Application::Result.new(files: files, parse_errors: parse_errors, iterations: 2)
  end

  let(:plain) { file_result("plain.rb", "PLAIN = 1\n") }
  let(:findings) do
    code = <<~RUBY
      class User < Types::BaseObject
        field :name, String, property: :name
        # graphql-modernize:disable GQLM101
      end
    RUBY
    result([file_result("user.rb", code), plain], parse_errors: [["broken.rb", ["no end", "no name"]]])
  end
  let(:diff) do
    <<~DIFF
      --- a/user.rb
      +++ b/user.rb
      @@ -1,4 +1,4 @@
       class User < Types::BaseObject
      -  field :name, String, property: :name
      +  field :name, String, method: :name
         # graphql-modernize:disable GQLM101
       end
    DIFF
  end

  it "reports the state of each offense, the changes, and the totals as text" do
    report = <<~TEXT
      broken.rb: parse error: no end, no name
      user.rb:2:24: [GQLM106] corrected Replace `property:` with `method:`
      user.rb:2:24: [GQLM106] conflicts_with=GQLM106 Replace `property:` with `method:`
      user.rb:3:3: [GQLM000] Unused suppression directive
    TEXT
    totals = "2 files inspected, 3 offenses, 1 files changed\n"

    expect(described_class.render("text", findings)).to eq("#{report}#{diff}#{totals}")
    expect(described_class.render("text", findings, diff: false)).to eq("#{report}#{totals}")
    expect(described_class.render("diff", findings)).to eq(diff)
  end

  it "reports lines and columns that start at 1 to GitHub" do
    warnings = [["2,col=24,title=GQLM106", "Replace `property:` with `method:`"]] * 2
    warnings << ["3,col=3,title=GQLM000", "Unused suppression directive"]

    expect(described_class.render("github", findings))
      .to eq(warnings.map { |place, message| "::warning file=user.rb,line=#{place}::#{message}\n" }.join)
  end

  it "escapes the colons and commas of a path for GitHub, but only line ends and percent signs of a message" do
    location = Prism.parse("a").value.location
    offense = GraphQL::Modernize::Offense.new(rule_id: "GQLM106", location: location, message: "50%: a,\r\nb",
                                              safety: :safe, path: "a:b,50%.rb", correctable: false)
    file = GraphQL::Modernize::Application::FileResult.new(source_file: nil, rewritten: nil, offenses: [offense])

    expect(described_class.render("github", result([file])))
      .to eq("::warning file=a%3Ab%2C50%25.rb,line=1,col=1,title=GQLM106::50%25: a,%0D%0Ab\n")
  end

  it "counts columns in characters" do
    file = file_result("user.rb", <<~RUBY)
      class User < Types::BaseObject
        field :name, String, description: "名前", property: :name
      end
    RUBY
    reports = %w[text github json sarif].to_h { |format| [format, described_class.render(format, result([file]))] }

    expect(reports["text"]).to start_with("user.rb:2:43: ")
    expect(reports["github"]).to start_with("::warning file=user.rb,line=2,col=43,")
    expect(JSON.parse(reports["json"]).dig("offenses", 0, "column")).to eq(43)
    expect(JSON.parse(reports["sarif"]).dig("runs", 0)).to include("columnKind" => "unicodeCodePoints")
    expect(reports["sarif"]).to include('"startColumn": 43')
  end

  it "reports every property of an offense as JSON" do
    offense = { "rule_id" => "GQLM106", "path" => "user.rb", "line" => 2, "column" => 24,
                "message" => "Replace `property:` with `method:`", "safety" => "safe", "correctable" => true,
                "corrected" => true, "conflicting_rule_id" => nil }
    unused = { "rule_id" => "GQLM000", "line" => 3, "column" => 3, "message" => "Unused suppression directive",
               "safety" => "manual", "correctable" => false, "corrected" => false }

    expect(JSON.parse(described_class.render("json", findings))).to eq(
      "files" => 2, "iterations" => 2,
      "parse_errors" => [{ "path" => "broken.rb", "errors" => ["no end", "no name"] }],
      "offenses" => [offense, offense.merge("corrected" => false, "conflicting_rule_id" => "GQLM106"),
                     offense.merge(unused)]
    )
  end

  it "reports regions that start at 1 as SARIF" do
    type = file_result("user.rb", "class User < Types::BaseObject\n  field :name, String, property: :name\nend\n")
    results = JSON.parse(described_class.render("sarif", result([type]))).dig("runs", 0, "results")

    expect(results.map { |entry| [entry["ruleId"], entry.dig("locations", 0, "physicalLocation", "region")] })
      .to eq([["GQLM106", { "startLine" => 2, "startColumn" => 24 }]] * 2)
  end

  it "describes an unused suppression directive as SARIF" do
    run = JSON.parse(described_class.render("sarif", findings)).dig("runs", 0)

    expect(run.dig("tool", "driver", "rules")).to include(
      { "id" => "GQLM000", "shortDescription" => { "text" => "Unused suppression directive" } }
    )
    expect(run["results"].map { |entry| entry["ruleId"] }).to include("GQLM000")
  end

  it "prints no more than the totals without offenses, and refuses unknown formats" do
    outputs = %w[text diff github].map { |format| described_class.render(format, result([plain])) }

    expect(outputs).to eq(["1 files inspected, 0 offenses, 0 files changed\n", "", ""])
    expect { described_class.render("xml", findings) }
      .to raise_error(GraphQL::Modernize::Error, "Unknown output format: xml")
  end
end
