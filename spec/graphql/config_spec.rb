# frozen_string_literal: true

require "tmpdir"

RSpec.describe GraphQL::Modernize::Config do
  it "loads YAML and normalizes rule options" do
    Dir.mktmpdir do |root|
      File.write(File.join(root, ".graphql-modernize.yml"), <<~YAML)
        include: ["graphql/**/*.rb"]
        apply_unsafe: true
        iterations: 2
        rules:
          GQLM401:
            enabled: true
      YAML

      config = described_class.load(root: root)

      expect(config.include_patterns).to eq(["graphql/**/*.rb"])
      expect(config.apply_unsafe).to be(true)
      expect(config.iterations).to eq(2)
      expect(config.rules.dig("GQLM401", "enabled")).to be(true)
    end
  end

  it "has safe defaults, also with an empty file" do
    Dir.mktmpdir do |root|
      [nil, ""].each do |yaml|
        File.write(File.join(root, ".graphql-modernize.yml"), yaml) if yaml
        config = described_class.load(root: root)

        expect(config).to have_attributes(
          include_patterns: ["app/graphql/**/*.rb", "lib/graphql/**/*.rb"],
          exclude_patterns: ["vendor/**/*", "tmp/**/*"],
          base_classes: {}, rules: {}, apply_unsafe: false, require_suppression_reason: false, iterations: 3,
          from_version: nil, target_version: nil, ruby_version: nil
        )
      end
    end
  end

  it "loads versions from the file and lets options override it" do
    Dir.mktmpdir do |root|
      File.write(File.join(root, ".graphql-modernize.yml"),
                 "from_version: '1.13'\ntarget_version: '2.5'\nruby_version: '3.3'\n")
      config = described_class.load(root: root, overrides: { target_version: "2.6", from_version: nil })

      expect(config).to have_attributes(from_version: "1.13", target_version: "2.6", ruby_version: "3.3")
    end
  end

  it "finds the file of a root in the home directory" do
    home = Dir.home
    Dir.mktmpdir do |root|
      File.write(File.join(root, ".graphql-modernize.yml"), "iterations: 7\n")
      ENV["HOME"] = root
      expect(described_class.load(root: "~")).to have_attributes(root: root, iterations: 7)
    ensure
      ENV["HOME"] = home
    end
  end

  it "rejects files that are not a plain mapping" do
    Dir.mktmpdir do |root|
      { "- include\n" => /root must be a mapping/, "a: [\n" => /Unable to load/,
        "include: &paths [a]\nexclude: *paths\n" => /Unable to load/ }.each do |yaml, message|
        File.write(File.join(root, ".graphql-modernize.yml"), yaml)
        expect { described_class.load(root: root) }.to raise_error(GraphQL::Modernize::Error, message)
      end
    end
  end

  it "accepts the settings of each rule only where they belong" do
    config = described_class.new(rules: { "GQLM307" => { "migration_errors" => false },
                                          "GQLM106" => { "enabled" => false } })

    expect(config.rule_options("GQLM307")).to eq("migration_errors" => false)
    expect(config.rule_enabled?(GraphQL::Modernize::Rules::PropertyOption.metadata)).to be(false)
    expect { described_class.new(rules: { "GQLM106" => { "migration_errors" => false } }) }
      .to raise_error(GraphQL::Modernize::Error, "Unknown settings for GQLM106: migration_errors")
  end

  it "rejects settings of the wrong type" do
    {
      "iterations must be an integer greater than or equal to 1" => [{ iterations: 0 }, { iterations: 1.5 },
                                                                     { iterations: "3" }],
      "base_classes must be a mapping" => [{ base_classes: ["BaseObject"] }],
      "rules must be a mapping" => [{ rules: ["GQLM106"] }],
      "Each rule configuration must be a mapping" => [{ rules: { "GQLM106" => true } }],
      "Boolean settings must be true or false" => [{ apply_unsafe: "yes" }, { require_suppression_reason: "yes" }],
      "include and exclude must be arrays of strings" => [{ include_patterns: "a" }, { exclude_patterns: "a" },
                                                          { include_patterns: [1] }, { exclude_patterns: [1] }]
    }.each do |message, settings|
      settings.each do |setting|
        expect { described_class.new(**setting) }.to raise_error(GraphQL::Modernize::Error, message)
      end
    end
  end

  it "rejects unknown settings" do
    Dir.mktmpdir do |root|
      File.write(File.join(root, ".graphql-modernize.yml"), "unknown: true\n")
      expect { described_class.load(root: root) }.to raise_error(GraphQL::Modernize::Error, /Unknown configuration/)
    end
  end

  it "reads a short target version as the newest release of that series" do
    config = described_class.new(from_version: "2.6.17", target_version: "2.6")

    expect(%w[2.0.0 2.6.13 2.7.0 3.0].select { |version| config.target_reaches?(version) }).to eq(%w[2.0.0 2.6.13])
    expect(described_class.new(from_version: "2.5", target_version: "2.6.0").target_reaches?("2.6.13")).to be(false)
    expect { described_class.new(from_version: "2.6.17", target_version: "2.6.5") }
      .to raise_error(GraphQL::Modernize::Error, /2\.6\.17.*2\.6\.5/)
  end

  it "rejects malformed nested settings and versions" do
    expect { described_class.new(base_classes: { object: "BaseObject" }) }
      .to raise_error(GraphQL::Modernize::Error, /base_classes/)
    expect { described_class.new(rules: { "GQLM401" => { "enabled" => "yes" } }) }
      .to raise_error(GraphQL::Modernize::Error, /enabled/)
    expect { described_class.new(target_version: "next") }
      .to raise_error(GraphQL::Modernize::Error, /version/)
    expect { described_class.new(base_classes: { typo: ["Base"] }) }
      .to raise_error(GraphQL::Modernize::Error, /base_classes kind/)
    expect { described_class.new(rules: { "GQLM9999" => {} }) }
      .to raise_error(GraphQL::Modernize::Error, /rule ID/)
    expect { described_class.new(from_version: "2.6", target_version: "2.5") }
      .to raise_error(GraphQL::Modernize::Error, /from_version/)
    expect { described_class.new(rules: { "GQLM307" => { "migration_errors" => "yes" } }) }
      .to raise_error(GraphQL::Modernize::Error, /migration_errors/)
    expect { described_class.new(base_classes: { object: [""] }) }
      .to raise_error(GraphQL::Modernize::Error, /class names/)
    expect { described_class.new(rules: { "GQLM401" => { "enable" => true } }) }
      .to raise_error(GraphQL::Modernize::Error, /Unknown settings/)
    expect { described_class.new(ruby_version: "latest") }
      .to raise_error(GraphQL::Modernize::Error, /ruby_version/)
    expect { described_class.new(ruby_version: 3.3) }
      .to raise_error(GraphQL::Modernize::Error, /ruby_version/)
    expect { described_class.new(target_version: 2.6) }
      .to raise_error(GraphQL::Modernize::Error, /version/)
    expect { described_class.new(target_version: " ") }
      .to raise_error(GraphQL::Modernize::Error, /empty/)
  end

  it "normalizes configured rule IDs" do
    config = described_class.new(rules: { "gqlm401" => { "enabled" => true } })

    expect(config.rule_enabled?(GraphQL::Modernize::Rules::RedundantRequiredTrue.metadata)).to be(true)
  end
end
