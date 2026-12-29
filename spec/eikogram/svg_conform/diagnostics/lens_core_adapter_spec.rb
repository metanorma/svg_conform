# frozen_string_literal: true

require "spec_helper"
require "tempfile"

RSpec.describe Eikogram::SvgConform::Diagnostics::LensCoreAdapter do
  let(:requirement) do
    Eikogram::SvgConform::Requirements::ViewboxRequiredRequirement.new(
      id: "viewbox_required", description: "d",
      citation_uri: "https://example.com/spec#viewbox",
      citation_label: "Spec viewBox"
    )
  end
  let(:profile) do
    Eikogram::SvgConform::Profile.new(
      name: "demo", specification_uri: "https://example.com/spec",
      specification_label: "Demo Spec", requirements: [requirement]
    )
  end
  let(:node) { Struct.new(:line, :column, :name).new(3, 5, "svg") }
  let(:context) { Eikogram::SvgConform::ValidationContext.new(nil, profile) }
  let(:result) { Eikogram::SvgConform::ValidationResult.new(nil, profile, context) }

  def add_all(data: {})
    context.add_error(node: node, message: "bad error", requirement_id: "viewbox_required",
                      data: data)
    context.add_error(node: node, message: "bad validity", requirement_id: "id_reference",
                      severity: :validity_error)
    context.add_warning(rule: Struct.new(:id).new("warn_rule"), node: node, message: "a warning")
    context.add_notice(rule: nil, node: node, message: "an info", requirement_id: "some_notice")
  end

  describe ".call" do
    it "runs an interface-only requirement without a coverage declaration" do
      duck = Class.new do
        include Eikogram::SvgConform::Interfaces::RequirementInterface

        def id = "duck"
        def type = "DuckReq"
      end.new
      duck_profile = Eikogram::SvgConform::Profile.new(name: "duck", requirements: [duck])
      svg = '<svg viewBox="0 0 1 1"><circle/></svg>'
      expect(duck).to receive(:validate_sax_element).twice.and_call_original

      validation = Eikogram::SvgConform::Validator.new.validate(svg, profile: duck_profile)

      expect(validation.errors).to be_empty
      counts = described_class.call(validation).coverage.counts
      expect(counts.fetch("svg")).to include("seen" => 1, "checked" => 0)
      expect(counts.fetch("circle")).to include("seen" => 1, "checked" => 0)
    end

    { "missing" => {}, "duplicate" => { id: "x" } }.each do |kind, options|
      it "keeps coverage from both requirements with #{kind} IDs" do
        requirements = [
          Eikogram::SvgConform::Requirements::ForbiddenContentRequirement.new(
            **options, forbidden_elements: ["script"],
          ),
          Eikogram::SvgConform::Requirements::ViewboxRequiredRequirement.new(**options),
        ]
        custom_profile = Eikogram::SvgConform::Profile.new(name: kind, requirements: requirements)
        svg = '<svg viewBox="0 0 1 1"><script/><circle/></svg>'
        validation = Eikogram::SvgConform::Validator.new.validate(svg, profile: custom_profile)
        counts = described_class.call(validation).coverage.counts

        expect(counts.fetch("script")).to include("seen" => 1, "checked" => 1, "errors" => 1)
        expect(counts.fetch("svg")).to include("seen" => 1, "checked" => 1)
        expect(counts.fetch("circle")).to include("seen" => 1, "checked" => 0)
      end
    end

    it "keeps prefixed names unchecked when a rule requires an exact match" do
      forbidden = Eikogram::SvgConform::Requirements::ForbiddenContentRequirement.new(
        id: "forbidden", forbidden_elements: ["script"],
      )
      exact_profile = Eikogram::SvgConform::Profile.new(name: "exact", requirements: [forbidden])
      svg = '<svg xmlns:svg="http://www.w3.org/2000/svg"><svg:script/><script/></svg>'
      counts = Eikogram::SvgConform::Validator.new.validate(svg, profile: exact_profile).coverage.counts

      expect(counts.fetch("svg:script")).to include("seen" => 1, "checked" => 0, "errors" => 0)
      expect(counts.fetch("script")).to include("seen" => 1, "checked" => 1, "errors" => 1)
    end

    it "counts SVG local-name matches only where the prefix resolves to SVG" do
      forbidden = Eikogram::SvgConform::Requirements::ForbiddenContentRequirement.new(
        id: "forbidden", forbidden_elements: ["script"], match_svg_local_names: true,
      )
      profile = Eikogram::SvgConform::Profile.new(name: "svg", requirements: [forbidden])
      svg = <<~SVG
        <svg xmlns:s="http://www.w3.org/2000/svg">
          <s:script/><s:script xmlns:s="urn:foreign"/><s:script/>
        </svg>
      SVG
      counts = Eikogram::SvgConform::Validator.new.validate(svg, profile: profile).coverage.counts

      expect(counts.fetch("s:script")).to include("seen" => 3, "checked" => 2, "errors" => 2)
    end

    %i[sax dom].each do |mode|
      it "counts prefixed elements in string validation with mode set to #{mode}" do
        svg = <<~SVG
          <svg:svg xmlns:svg="http://www.w3.org/2000/svg">
            <svg:animate dur="1s"/><svg:script/><svg:circle/>
          </svg:svg>
        SVG
        validator = Eikogram::SvgConform::Validator.new(mode: mode)
        counts = validator.validate(svg, profile: :svg_1_1_full_static).coverage.counts

        expect(counts.fetch("svg:animate")).to include("seen" => 1, "checked" => 1, "errors" => 2)
        expect(counts.fetch("svg:script")).to include("seen" => 1, "checked" => 1, "errors" => 1)
        expect(counts.fetch("svg:circle")).to include("seen" => 1, "checked" => 0)
      end
    end

    it "counts every element checked by a namespace-only profile, including rejected names" do
      namespace = Eikogram::SvgConform::Requirements::NamespaceRequirement.new(
        id: "ns", allowed_namespaces: ["http://www.w3.org/2000/svg"],
      )
      namespace_profile = Eikogram::SvgConform::Profile.new(name: "ns", requirements: [namespace])
      svg = <<~SVG
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:x="http://example.com/x" viewBox="0 0 10 10">
          <circle r="1"/><rect width="1" height="1"/><x:foo/><script/><text>hi</text>
        </svg>
      SVG
      validation = Eikogram::SvgConform::Validator.new.validate(svg, profile: namespace_profile)
      counts = described_class.call(validation).coverage.counts

      expect(counts.fetch("x:foo")).to include("seen" => 1, "checked" => 1, "errors" => 1)
      %w[svg circle rect script text].each do |name|
        expect(counts.fetch(name)).to include("seen" => 1, "checked" => 1, "errors" => 0)
      end
    end

    def file_counts(svg, mode:, profile:)
      Tempfile.create(["attributes", ".svg"]) do |file|
        file.write(svg)
        file.flush
        validator = Eikogram::SvgConform::Validator.new(mode: mode)
        validation = validator.validate_file(file.path, profile: profile)
        described_class.call(validation).coverage.counts
      end
    end

    %i[sax dom].each do |mode|
      it "counts only applicable ID references for lucid_fix in #{mode} mode" do
        svg = <<~SVG
          <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1">
            <g id="target"/>
            <a href="#target"/>
            <use href="#target"/>
            <rect fill="red"/><rect fill="url(#target)"/>
            <rect style="fill: url(#missing)"/>
          </svg>
        SVG
        counts = file_counts(svg, mode: mode, profile: :lucid_fix)

        expect(counts.fetch("a")).to include("seen" => 1, "checked" => 0)
        expect(counts.fetch("use")).to include("seen" => 1, "checked" => 1)
        expect(counts.fetch("rect")).to include("seen" => 3, "checked" => 2, "errors" => 1)
      end

      it "counts external references using an alternate XLink prefix in #{mode} mode" do
        svg = <<~SVG
          <svg xmlns="http://www.w3.org/2000/svg" xmlns:ref="http://www.w3.org/1999/xlink">
            <image ref:href="http://example.com/a.png"/>
            <image ref:href="#local"/>
            <image ref:title="title"/>
          </svg>
        SVG
        counts = file_counts(svg, mode: mode, profile: :svg_2_secure_static)

        expect(counts.fetch("image")).to include("seen" => 3, "checked" => 2, "errors" => 1)
      end

      it "counts a group checked only by its namespaced attribute in #{mode} mode" do
        svg = '<svg xmlns:lucid="lucid" viewBox="0 0 1 1"><g lucid:page-tab-id="0"/><g/></svg>'
        counts = file_counts(svg, mode: mode, profile: :lucid_fix)

        expect(counts.fetch("g")).to include("seen" => 2, "checked" => 1, "errors" => 1)
      end

      it "counts each occurrence covered by attributes once in #{mode} mode" do
        svg = <<~SVG
          <svg xmlns="http://www.w3.org/2000/svg">
            <image href="http://example.com/a.png"/>
            <rect fill="url(http://example.com/paint)" onclick="x()"/>
            <rect fill="red"/><rect width="1"/>
            <circle onpointerdown="x()"/>
          </svg>
        SVG
        counts = file_counts(svg, mode: mode, profile: :svg_2_secure_static)

        expect(counts.fetch("image")).to include("seen" => 1, "checked" => 1, "errors" => 1)
        expect(counts.fetch("rect")).to include("seen" => 3, "checked" => 2, "errors" => 2)
        expect(counts.fetch("circle")).to include("seen" => 1, "checked" => 1, "errors" => 1)
      end
    end

    it "reports uncovered elements as seen but unchecked in LensCore and JSON" do
      svg = '<svg viewBox="0 0 10 10"><circle/></svg>'
      validation = Eikogram::SvgConform::Validator.new.validate(svg, profile: profile)
      report = described_class.call(validation)

      expect(report.coverage.counts.fetch("svg")).to include("seen" => 1, "checked" => 1)
      expect(report.coverage.counts.fetch("circle")).to include("seen" => 1, "checked" => 0)
      expect(JSON.parse(validation.to_json).fetch("coverage")).to eq(report.coverage.to_h)
    end

    it "reports SAX coverage by element name for a fixture SVG" do
      fixture = File.expand_path("../../../fixtures/diagnostics/external-reference-info.svg",
                                 __dir__)
      validation = Eikogram::SvgConform::Validator.new.validate_file(fixture)
      report = described_class.call(validation)
      counters = { "seen" => 1, "checked" => 1, "errors" => 0,
                   "warnings" => 0, "infos" => 0 }

      expect(report.coverage.unit).to eq("element")
      expect(report.coverage.counts).to eq(
        "svg" => counters, "a" => counters.merge("infos" => 1), "rect" => counters,
      )
      expect(JSON.parse(validation.to_json).fetch("coverage")).to eq(report.coverage.to_h)
    end

    { "viewBox='0 0 10 10'" => true, "" => false }.each do |attributes, valid|
      it "round-trips a #{valid ? 'valid' : 'invalid'} SVG report without ledger keys" do
        svg = "<svg xmlns='http://www.w3.org/2000/svg' #{attributes}/>"
        validation = Eikogram::SvgConform::Validator.new.validate(svg)
        report = described_class.call(validation)
        json = LensCore::Renderers::Json.render(report)
        parsed = LensCore::Parsers::Json.parse(json)
        document = JSON.parse(json)
        schema = LensCore::Schema.document

        expect(parsed).to eq(report)
        expect(LensCore::Renderers::Json.render(parsed)).to eq(json)
        expect(document).to include(*schema.fetch("required"))
        expect(document).to include("valid" => valid,
                                    "schema_version" => schema.dig("properties", "schema_version", "const"))
        expect(document).not_to have_key("conversion")
        expect(document.fetch("diagnostics")).to all(
          include(*schema.dig("$defs", "diagnostic", "required")),
        )
        expect(document.fetch("diagnostics")).to all(satisfy { |diagnostic| !diagnostic.key?("disposition") })
      end
    end

    it "maps all four channels to one schema-valid report in channel order" do
      add_all
      report = described_class.call(result, filename: "f.svg")

      expect(report).to be_a(LensCore::Report)
      expect(report.valid).to be(false)
      expect(report.summary).to eq("errors" => 2, "warnings" => 1, "infos" => 1)
      expect(report.diagnostics.map { |d| [d.severity, d.requirement_id] }).to eq(
        [%w[error viewbox_required], %w[error id_reference],
         %w[warning warn_rule], %w[info some_notice]],
      )
      expect(report.diagnostics[1].kind).to eq("validity")
      expect(report.diagnostics[3].kind).to eq("notice")
      expect(report.extensions["file"]).to eq("f.svg")

      reparsed = LensCore::Parsers::Json.parse(LensCore::Renderers::Json.render(report))
      expect(reparsed).to eq(report)
    end

    it "round-trips all four channels without ledger keys" do
      add_all
      report = described_class.call(result)
      json = LensCore::Renderers::Json.render(report)
      document = JSON.parse(json)
      diagnostics = document.fetch("diagnostics")
      expect(diagnostics.map { |diagnostic| diagnostic.fetch("severity") })
        .to eq(%w[error error warning info])
      expect(document).not_to have_key("conversion")
      expect(diagnostics).to all(satisfy { |diagnostic| !diagnostic.key?("disposition") })

      reparsed = LensCore::Parsers::Json.parse(json)
      expect(reparsed).to eq(report)
      expect(LensCore::Renderers::Json.render(reparsed)).to eq(json)
    end

    it "keeps validity based on errors and validity errors only" do
      context.add_warning(rule: "w", node: node, message: "w")
      context.add_notice(rule: nil, node: node, message: "i", requirement_id: "x")

      expect(described_class.call(result).valid).to be(true)
    end

    it "carries location, remediation fields and explicit IDs" do
      add_all
      error = described_class.call(result).diagnostics.first

      expect(error.location.line).to eq(3)
      expect(error.location.column).to eq(5)
      expect(error.remediation).to eq("Add missing viewBox attribute")
      expect(error.context).to include("element" => "svg", "fixable" => false,
                                       "remediation_type" => "add")
    end

    it "maps source-level line and column data to an XML location" do
      context.add_error(node: nil, message: "css", requirement_id: "viewbox_required",
                        data: { line: 7, column: 2 })
      context.add_error(node: nil, message: "bad", requirement_id: "viewbox_required",
                        data: { line: 0, column: "x" })
      context.add_error(node: node, message: "node", requirement_id: "viewbox_required",
                        data: { line: 99 })
      first, second, third = described_class.call(result).diagnostics

      expect(first.location.to_h).to include("line" => 7, "column" => 2)
      expect(second.location).to be_nil
      expect(third.location.line).to eq(3)
    end

    it "turns profile and requirement citations into LensCore citations" do
      add_all
      report = described_class.call(result)

      expect(report.profile.citations.map(&:to_h)).to eq(
        [{ "uri" => "https://example.com/spec", "label" => "Demo Spec" }],
      )
      expect(report.diagnostics.first.citations.map(&:uri)).to eq(["https://example.com/spec#viewbox"])
      expect(report.diagnostics[2].citations).to eq([])
    end

    it "only includes a timestamp when supplied" do
      add_all
      expect(described_class.call(result).timestamp).to be_nil
      expect(described_class.call(result, timestamp: "2026-10-23T00:00:00Z").to_h["timestamp"])
        .to eq("2026-10-23T00:00:00Z")
    end

    it "normalizes symbols in issue data to JSON primitives" do
      add_all(data: { attribute: :fill, nested: [1, { ok: true }] })
      data = described_class.call(result).diagnostics.first.context["data"]

      expect(data).to eq("attribute" => "fill", "nested" => [1, { "ok" => true }])
    end

    it "fails deterministically for JSON-unsafe issue data" do
      add_all(data: { thing: Object.new })

      expect { described_class.call(result) }
        .to raise_error(Eikogram::SvgConform::Diagnostics::UnsupportedContextError,
                        /unsupported value of type Object at data\.thing/)
    end
  end

  describe "profile loading" do
    it "keeps citations through YAML loading" do
      loaded = Eikogram::SvgConform::Profile.from_yaml(<<~YAML)
        name: yaml_demo
        specification_uri: https://example.com/s
        specification_label: S
        requirements:
          - id: viewbox_required
            type: ViewboxRequiredRequirement
            citation_uri: https://example.com/s#v
            citation_label: V
      YAML

      expect(loaded.specification_uri).to eq("https://example.com/s")
      expect(loaded.get_requirement("viewbox_required").citation_uri).to eq("https://example.com/s#v")
      expect(loaded.get_requirement("viewbox_required").citation_label).to eq("V")
    end
  end
end
