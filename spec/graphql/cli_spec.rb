# frozen_string_literal: true

require "stringio"
require "tmpdir"
require "fileutils"

RSpec.describe GraphQL::Modernize::CLI do
  def invoke(*arguments)
    out = StringIO.new
    err = StringIO.new
    status = described_class.start(arguments, out: out, err: err)
    [status, out.string, err.string]
  end

  def in_project(files)
    Dir.mktmpdir do |root|
      files.each do |name, content|
        FileUtils.mkdir_p(File.dirname(File.join(root, name)))
        File.write(File.join(root, name), content)
      end
      Dir.chdir(root) { yield root }
    end
  end

  def rule_ids(*arguments)
    status, output, error = invoke("run", *arguments, "--format", "json", "--jobs", "1")
    raise error if status == 2

    JSON.parse(output).fetch("offenses").map { |offense| offense.fetch("rule_id") }.uniq
  end

  def git(*arguments)
    system("git", "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false",
           *arguments, out: File::NULL, exception: true)
  end

  let(:legacy_field) { "class Type < Types::BaseObject\n  field :name, String, property: :name\nend\n" }

  it "prints its version and its commands" do
    %w[version --version -v].each { |argument| expect(invoke(argument)).to eq([0, "#{GraphQL::Modernize::VERSION}\n", ""]) }
    %w[help --help -h].each do |argument|
      status, output, = invoke(argument)
      expect([status, *described_class::COMMANDS.reject { |command| output.include?("  #{command} ") }]).to eq([0])
    end
    status, output, error = invoke("run", "--help")
    expect([status, error]).to eq([0, ""])
    expect(output).to start_with("Usage: graphql-modernize run [PATHS...] [options]\n")
    expect(output).to include("--write")
  end

  it "runs a dry-run and emits machine-readable output" do
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "app/graphql"))
      path = File.join(root, "app/graphql/type.rb")
      File.write(path, "class Type < Types::BaseObject\n  field :name, String, property: :name\nend\n")

      Dir.chdir(root) do
        status, output, error = invoke("run", "--only", "GQLM106", "--format", "json", "--jobs", "1")
        parsed = JSON.parse(output)

        expect(status).to eq(0)
        expect(error).to be_empty
        expect(parsed.fetch("offenses").first.fetch("rule_id")).to eq("GQLM106")
        expect(File.read(path)).to include("property: :name")
      end
    end
  end

  it "names files relative to the current directory, as GitHub expects them" do
    Dir.mktmpdir do |root|
      Dir.mkdir(File.join(root, "my types"))
      source = "class Type < Types::BaseObject\n  field :name, String, property: :name\nend\n"
      File.write(File.join(root, "my types", "type.rb"), source)
      Dir.chdir(root) do
        text, github, sarif = %w[text github sarif].map do |format|
          invoke("run", "my types/type.rb", "--only", "GQLM106", "--format", format, "--jobs", "1")[1]
        end
        run = JSON.parse(sarif).fetch("runs").first

        expect(text).to start_with("my types/type.rb:2:24: [GQLM106]")
        expect(github).to start_with("::warning file=my types/type.rb,line=2,")
        location = run.dig("results", 0, "locations", 0, "physicalLocation")
        expect(location.dig("artifactLocation", "uri")).to eq("my%20types/type.rb")
        expect(run.dig("tool", "driver", "rules", 0, "helpUri")).to end_with("/blob/main/docs/rules/GQLM106.md")
      end
    end
  end

  it "writes with an explicit safety override" do
    Dir.mktmpdir do |root|
      path = File.join(root, "type.rb")
      File.write(path, "class Type < Types::BaseObject\n  field :name, String, property: :name\nend\n")

      Dir.chdir(root) do
        status, = invoke("run", path, "--only", "GQLM106", "--write", "--force", "--no-diff", "--jobs", "1")
        expect(status).to eq(0)
        expect(File.read(path)).to include("method: :name")
      end
    end
  end

  it "lists and explains registered rules" do
    expect(invoke("list")[1]).to include("GQLM106")
    Dir.mktmpdir do |root|
      Dir.chdir(root) do
        explanation = invoke("explain", "GQLM106")[1]
        expect(explanation).to include("safety: safe", "# GQLM106")
      end
    end
  end

  it "explains when a rule applies, and shows its guide if it has one" do
    status, output, = invoke("explain", "GQLM101")
    expect(status).to eq(0)
    expect(output).to start_with("GQLM101: Migrate the `.define` DSL to the class-based API\nsafety: manual\n" \
                                 "since: 1.10.0\nremoved_in: 2.0.0\n\n# GQLM101")
    expect(invoke("explain", "GQLM309")[1])
      .to start_with("GQLM309: Review what rescue_from handlers return\nsafety: manual\n\n# GQLM309")

    Class.new(GraphQL::Modernize::Rules::Base) { rule id: "GQLM994", safety: :safe, summary: "without a guide" }
    expect(invoke("explain", "gqlm994")).to eq([0, "GQLM994: without a guide\nsafety: safe\n", ""])
  end

  it "refuses arguments and options that a command does not take" do
    {
      %w[list extra] => "Unexpected arguments: extra", %w[list --bogus] => "invalid option: --bogus",
      %w[doctor extra] => "Unexpected arguments: extra", %w[version extra] => "Unexpected arguments: extra",
      %w[--version extra] => "Unexpected arguments: extra", %w[explain] => "Specify exactly one RULE_ID",
      %w[explain GQLM101 GQLM102] => "Specify exactly one RULE_ID", %w[explain --bogus] => "invalid option: --bogus",
      %w[explain GQLM9999] => "unknown rule: GQLM9999"
    }.each do |arguments, message|
      expect([arguments, *invoke(*arguments)]).to eq([arguments, 2, "", "graphql-modernize: #{message}\n"])
    end
    expect(invoke("list").first).to eq(0)
  end

  it "reports the configuration and the versions that `doctor` detects" do
    versions = "configuration: ok\nruby: #{RUBY_VERSION}\nastel: #{Astel::VERSION}\n"
    in_project("app/graphql/type.rb" => legacy_field) do
      expect(invoke("doctor")).to eq([0, "#{versions}graphql: unknown -> unknown\nfiles: 1\n", ""])

      File.write("Gemfile.lock", "GEM\n  specs:\n    graphql-batch (0.6.0)\n      graphql (>= 1.12.18)\n    " \
                                 "graphql (2.5.3)\n      base64\n")
      expect(invoke("doctor")).to eq([0, "#{versions}graphql: 2.5.3 -> 2.5.3\nfiles: 1\n", ""])

      File.write(".graphql-modernize.yml", "target_version: '2.6'\n")
      expect(invoke("doctor")[1]).to include("graphql: 2.5.3 -> 2.6\n")
    end
  end

  it "selects rules by ID and by the versions between which the project moves" do
    code = "UserType = GraphQL::ObjectType.define {}\n#{legacy_field}" \
           "class AppSchema < GraphQL::Schema\n  rescue_from(KeyError) { 'x' }\nend\n"
    in_project("app/graphql/type.rb" => code) do
      only = %w[--only GQLM101,GQLM106,GQLM309]
      expect(rule_ids(*only)).to match_array(%w[GQLM101 GQLM106 GQLM309])
      expect(rule_ids(*only, "--except", "gqlm106")).to match_array(%w[GQLM101 GQLM309])
      expect(rule_ids(*only, "--target-version", "1.11")).to match_array(%w[GQLM101 GQLM309])
      expect(rule_ids(*only, "--target-version", "1.9")).to eq(%w[GQLM309])
      expect(rule_ids(*only, "--from-version", "2.0")).to match_array(%w[GQLM101 GQLM106])
    end
  end

  it "applies unsafe corrections, a Ruby version, and an iteration limit from the options" do
    in_project("type.rb" => "class FindUser < GraphQL::Function\nend\n", "old.rb" => "record[key: 1] = 2\n",
               "slow.rb" => legacy_field.sub("property: :name", <<~RUBY.chomp)) do
                 property: :name, # why
                   field: nil, function: nil, null: true
               RUBY
      expect(invoke("run", "type.rb", "--only", "GQLM103", "--format", "diff", "--jobs", "1")).to eq([1, "", ""])
      status, output, = invoke("run", "type.rb", "--only", "GQLM103", "--unsafe", "--format", "diff", "--no-color")
      expect(status).to eq(0)
      expect(output).to include("+class FindUser < GraphQL::Schema::Resolver")

      errors = [[], ["--ruby-version", "3.3"]].map do |version|
        output = invoke("run", "old.rb", "--only", "GQLM103", "--format", "json", *version)[1]
        JSON.parse(output).fetch("parse_errors").length
      end
      expect(errors).to eq([1, 0])

      slow = ["run", "slow.rb", "--only", "GQLM106,GQLM107,GQLM402", "--jobs", "1"]
      expect(invoke(*slow).first).to eq(0)
      expect(invoke(*slow, "--iterations", "1")).to match([2, "", /did not converge after 1 retry iterations/])
    end
  end

  it "exits with 1 for the offenses that the fail level names" do
    levels = [[], *%w[any manual unsafe none].map { |level| ["--fail-level", level] }]
    in_project("manual.rb" => "UserType = GraphQL::ObjectType.define {}\n", "unsafe.rb" => <<~RUBY) do
      class Rename < GraphQL::Relay::Mutation
      end
    RUBY
      statuses = %w[manual.rb unsafe.rb].map do |path|
        levels.map { |level| invoke("run", path, "--only", "GQLM101,GQLM201", "--jobs", "1", *level).first }
      end

      expect(statuses).to eq([[1, 1, 1, 1, 0], [1, 1, 0, 1, 0]])
    end
  end

  it "prints a diff unless told not to" do
    in_project("type.rb" => legacy_field) do
      run = ["run", "type.rb", "--only", "GQLM106", "--jobs", "1"]
      expect(invoke(*run)[1]).to include("+  field :name, String, method: :name")
      expect(invoke(*run, "--no-diff")[1]).not_to include("+  field")
    end
  end

  it "accepts parse errors unless the check is strict" do
    in_project("broken.rb" => "class Broken <\n", "type.rb" => legacy_field) do
      expect(invoke("run", "broken.rb", "type.rb", "--only", "GQLM106", "--jobs", "1").values_at(0, 2)).to eq([0, ""])
      expect(invoke("run", "broken.rb", "type.rb", "--only", "GQLM106", "--jobs", "1", "--strict").first).to eq(2)
      expect(invoke("run", "type.rb", "--only", "GQLM106", "--jobs", "1", "--strict").first).to eq(0)
    end
  end

  it "rewrites only a clean Git working tree unless forced" do
    write = ["run", "app/type.rb", "--only", "GQLM106", "--write", "--jobs", "1"]
    in_project("app/type.rb" => legacy_field) do
      expect(invoke(*write)).to match([2, "", /must run inside a Git working tree/])

      git("init", "--quiet")
      expect(invoke(*write)).to match([2, "", /working tree is not clean/])
      expect(File.read("app/type.rb")).to eq(legacy_field)

      git("add", ".")
      git("commit", "--quiet", "--message", "Add a type")
      expect(invoke(*write).values_at(0, 2)).to eq([0, ""])
      expect(File.read("app/type.rb")).to include("method: :name")
    end
  end

  it "saves the report, but never through another name of a source file" do
    in_project("type.rb" => legacy_field, "report.txt" => "old report\n") do
      report = ["run", "type.rb", "--only", "GQLM106", "--no-diff", "--jobs", "1", "--out"]
      %w[report.txt new.txt].each do |path|
        expect(invoke(*report, path)).to eq([0, "", ""])
        expect(File.read(path)).to end_with("1 files inspected, 1 offenses, 1 files changed\n")
      end

      File.symlink("type.rb", "link.txt")
      expect(invoke(*report, "link.txt")).to match([2, "", /--out must differ from every input file/])
      expect(File.read("type.rb")).to eq(legacy_field)
    end
  end

  it "returns exit 2 for invalid worker counts and output paths" do
    expect(invoke("run", "--jobs", "0").then { |status, _out, error| [status, error] })
      .to match([2, /jobs/])
    expect(invoke("run", "--out", "/missing/directory/result.json").first).to eq(2)
    expect(invoke("run", "--except", "GQLM9999").first).to eq(2)
  end

  it "never overwrites a source file with reporter output" do
    Dir.mktmpdir do |root|
      path = File.join(root, "type.rb")
      source = "class Type < Types::BaseObject\n  field :name, String, property: :name\nend\n"
      File.write(path, source)

      Dir.chdir(root) do
        status, _output, error = invoke("run", path, "--only", "GQLM106", "--write", "--force",
                                        "--out", path, "--jobs", "1")
        expect(status).to eq(2)
        expect(error).to include("--out")
        expect(File.read(path)).to eq(source)
      end
    end
  end

  it "runs a default-disabled rule when explicitly selected" do
    Dir.mktmpdir do |root|
      path = File.join(root, "type.rb")
      File.write(path, <<~RUBY)
        class Type < Types::BaseObject
          argument :id, ID, required: true
        end
      RUBY

      Dir.chdir(root) do
        status, output, = invoke("run", path, "--only", "GQLM401", "--jobs", "1", "--no-diff")
        expect(status).to eq(0)
        expect(output).to include("GQLM401")
      end
    end
  end

  it "warns about parse errors in diff-oriented formats" do
    Dir.mktmpdir do |root|
      path = File.join(root, "broken.rb")
      File.write(path, "class Broken <\n")

      status, _output, error = invoke("run", path, "--format", "github", "--strict", "--jobs", "1")
      expect(status).to eq(2)
      expect(error).to include("parse error")
    end
  end

  it "does not write any source when strict parsing fails" do
    Dir.mktmpdir do |root|
      valid = File.join(root, "valid.rb")
      broken = File.join(root, "broken.rb")
      source = "class Type < Types::BaseObject\n  field :name, String, property: :name\nend\n"
      File.write(valid, source)
      File.write(broken, "class Broken <\n")

      status, = invoke("run", valid, broken, "--only", "GQLM106", "--write", "--force",
                       "--strict", "--jobs", "1")

      expect(status).to eq(2)
      expect(File.read(valid)).to eq(source)
    end
  end
end
