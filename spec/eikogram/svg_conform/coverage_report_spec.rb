# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::SvgConform::CoverageMatrix do # rubocop:disable RSpec/SpecFilePathFormat
  describe ".summary" do
    it "includes pattern-only checks and counts shared patterns once" do
      profile = Eikogram::SvgConform::Profiles.get(:base)

      expect(described_class.summary(profile)).to eq(
        requirements: 3, covered_requirements: 3, document_scope: 0,
        elements: 1, attributes: 2, attribute_patterns: 4
      )
    end

    it "separates whole-document rules from checks with declared names" do
      profile = Eikogram::SvgConform::Profiles.get(:svg_1_1_full_static)

      expect(described_class.summary(profile)).to include(
        requirements: 7, covered_requirements: 1, document_scope: 6,
      )
    end
  end

  describe ".report" do
    it "serializes the release snapshot through YamlIO" do
      expect(Eikogram::SvgConform::YamlIO).to receive(:dump).and_call_original

      described_class.report
    end

    it "produces the same safe YAML when Psych ignores stringify_names" do
      expected = described_class.report
      allow(Eikogram::SvgConform::YamlIO).to receive(:dump).and_wrap_original do |dump, data, **_options|
        dump.call(data)
      end

      report = described_class.report
      expect(YAML.safe_load(report)).to eq(YAML.safe_load(expected))
      expect(report).to eq(expected)
    end

    it "matches the committed report for the current gem version" do
      path = File.expand_path("../../../data/coverage/profiles.yml", __dir__)
      report = described_class.report

      expect(report).to eq(File.binread(path))
      expect(YAML.safe_load(report).fetch("version")).to eq(Eikogram::SvgConform::VERSION)
    end

    it "includes every shipped matrix even with a partially populated cache" do
      Eikogram::SvgConform::Profiles.get(:base)
      profiles = YAML.safe_load(described_class.report).fetch("profiles")
      paths = Dir.glob(File.join(Eikogram::SvgConform::Profile::PROFILES_DIR, "*.yml"))

      expect(profiles.keys).to eq(paths.map { |path| File.basename(path, ".yml") })
      paths.each do |path|
        profile = Eikogram::SvgConform::Profile.load_from_file(path)
        entry = profiles.fetch(File.basename(path, ".yml"))

        expect(entry.fetch("summary")).to eq(described_class.summary(profile).transform_keys(&:to_s))
        matrix = profile.coverage_matrix
        expect(entry.fetch("matrix").keys).to eq(matrix.keys.sort)
        matrix.each do |id, requirement|
          expect(entry.fetch("matrix").fetch(id)).to eq(
            "type" => requirement.fetch(:type),
            "coverage" => requirement.fetch(:coverage).transform_keys(&:to_s),
          )
        end
      end
    end
  end
end
