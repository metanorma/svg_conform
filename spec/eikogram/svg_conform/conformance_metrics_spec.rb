# frozen_string_literal: true

require "spec_helper"
require_relative "../../../script/conformance_metrics"

RSpec.describe ConformanceMetrics do
  let(:committed_path) do
    File.expand_path("../../../data/conformance_metrics.json", __dir__)
  end
  let(:committed) { JSON.parse(File.read(committed_path)) }
  let(:measured) { JSON.parse(described_class.json) }

  it "matches the committed measurement byte for byte when regenerated" do
    expect(described_class.json).to eq(File.read(committed_path)),
                                        "data/conformance_metrics.json is stale; run `rake conformance:metrics`"
  end

  it "measures every shipped profile once, ordered by name" do
    names = measured.fetch("profiles").map { |row| row.fetch("profile") }
    expect(names).to eq(Eikogram::SvgConform::Profiles.list.sort)
  end

  it "states a definition for every measure it publishes" do
    expect(measured.fetch("definitions").keys).to match_array(
      %w[rules registered_percent fixture_pass_percent svg2_delta_percent],
    )
    expect(measured.fetch("definitions").values).to all(be_a(String).and(satisfy { |s| s.end_with?(".") }))
  end

  it "derives every percentage from its published counts" do
    measured.fetch("profiles").each do |row|
      expected_registered = (100.0 * row.fetch("registered") / row.fetch("rules")).round(1)
      expect(row.fetch("registered_percent"), row.fetch("profile")).to eq(expected_registered)

      deltas = row.fetch("svg2_deltas")
      expected_delta = (100.0 * deltas.fetch("addressed") / deltas.fetch("in_scope")).round(1)
      expect(deltas.fetch("percent"), row.fetch("profile")).to eq(expected_delta)

      fixtures = row.fetch("fixtures")
      next if fixtures.nil?

      expected_fixture = (100.0 * fixtures.fetch("passed") / fixtures.fetch("total")).round(1)
      expect(fixtures.fetch("percent"), row.fetch("profile")).to eq(expected_fixture)
      expect(fixtures.fetch("passed")).to be <= fixtures.fetch("total")
    end
  end

  it "counts the declared requirement rules of each profile" do
    measured.fetch("profiles").each do |row|
      profile = Eikogram::SvgConform::Profiles.get(row.fetch("profile"))
      rules = Array(profile.requirements).sum do |requirement|
        categories = requirement.respond_to?(:categories) ? Array(requirement.categories) : []
        categories.empty? ? 1 : categories.size
      end
      expect(row.fetch("rules"), row.fetch("profile")).to eq(rules)
      expect(row.fetch("registered")).to be <= rules
    end
  end

  it "publishes fixture pass rates only for profiles that ship a fixture corpus" do
    measured.fetch("profiles").each do |row|
      root = File.join(described_class::FIXTURES, row.fetch("profile"))
      if File.directory?(root)
        total = Dir.glob(File.join(root, "{valid,invalid}", "*.svg")).size
        expect(row.fetch("fixtures").fetch("total"), row.fetch("profile")).to eq(total)
      else
        expect(row.fetch("fixtures"), row.fetch("profile")).to be_nil
      end
    end
  end
end
