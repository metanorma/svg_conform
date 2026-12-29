# frozen_string_literal: true

require "spec_helper"
require "rake"
require "tmpdir"

Rake.application.rake_require("tasks/coverage")

RSpec.describe Eikogram::SvgConform::CoverageMeasured do
  it "sums element counts across parsed fixtures and discards partial SAX counts" do
    source = File.expand_path("../../fixtures/profiles/svg_1_1_full_static", __dir__)
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "fuzz"))
      FileUtils.cp(File.join(source, "valid/css.svg"), File.join(root, "fuzz"))
      FileUtils.mkdir_p(File.join(root, "inputs"))
      FileUtils.cp(File.join(source, "valid/minimal-full.svg"), root)
      FileUtils.cp(File.join(source, "invalid/script.svg"), File.join(root, "inputs"))
      FileUtils.cp(File.join(source, "invalid/malformed-xml.svg"), root)

      report = YAML.safe_load(described_class.report(root))
      expect(report.fetch("fuzz_skipped")).to eq(1)
      profile = report.fetch("profiles").fetch("svg_2_secure_static")
      expect(profile).to include("files_read" => 3, "parse_failures" => 1)
      # Only minimal-full.svg's rect has a fill attribute checked by this profile.
      expect(profile.fetch("elements").fetch("rect")).to eq(
        "seen" => 2, "checked" => 1, "errors" => 0, "warnings" => 0, "infos" => 0,
      )
      expect(profile.fetch("elements").fetch("script")).to include(
        "seen" => 1, "checked" => 1, "errors" => be_positive,
      )
    end
  end

  it "matches the committed report across all shipped profiles" do
    path = File.expand_path("../../../data/coverage/measured.yml", __dir__)
    report = described_class.report
    expect(report).to eq(File.read(path, universal_newline: true))

    snapshot = YAML.safe_load(report)
    expect(snapshot.fetch("version")).to eq(Eikogram::SvgConform::VERSION)
    names = Eikogram::SvgConform::Profiles::PROFILE_NAMES.map(&:to_s).sort
    expect(snapshot.fetch("profiles").keys).to eq(names)
  end
end
