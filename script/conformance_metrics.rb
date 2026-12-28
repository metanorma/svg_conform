#!/usr/bin/env ruby
# frozen_string_literal: true

# Measures the shipped SVG profiles from the library itself.
#
# Output is deterministic JSON (no timestamps, sorted keys). The committed
# data/conformance_metrics.json is this script's output; the spec suite fails
# when the committed file and a fresh measurement differ.
#
# Measures, per shipped profile:
#
#   rules         Declared requirement rules (a requirement's categories
#                 expand into one rule each; others count as one).
#   registered    Rules whose YAML type resolves to a shipped requirement
#                 class that overrides at least one validation hook.
#   fixtures      Validation fixtures under spec/fixtures/profiles/<profile>:
#                 a valid fixture passes when validation reports no error, an
#                 invalid fixture passes when validation reports at least one.
#   svg2_deltas   In-scope SVG 2 CR Appendix K.2 deltas (the profile status is
#                 not out_of_scope): the delta is addressed when its recorded
#                 checks pass against the live validator - every listed check
#                 reports the expected requirement id and message, and every
#                 accepted example validates cleanly.

require "json"
require "yaml"
require_relative "../lib/eikogram/svg_conform"

module ConformanceMetrics
  ROOT = File.expand_path("..", __dir__).freeze
  FIXTURES = File.join(ROOT, "spec/fixtures/profiles").freeze
  DELTAS = File.join(ROOT, "data/svg_2/feature_deltas.yml").freeze
  SCHEMA = 1
  VALIDATION_HOOKS = %i[
    check validate_document validate_sax_element validate_sax_complete
    validate_source collect_sax_data
  ].freeze

  module_function

  def build
    profiles = Eikogram::SvgConform::Profiles.list.sort.map { |name| measure(name) }
    {
      "schema" => SCHEMA,
      "source" => "https://github.com/eikogram/eikogram-svg-conform",
      "generated_by" => "script/conformance_metrics.rb",
      "definitions" => definitions,
      "profiles" => profiles,
    }
  end

  def definitions
    {
      "rules" => "Declared requirement rules of the profile; a requirement with named categories counts one rule per category, every other requirement counts one.",
      "registered_percent" => "Percentage of the profile's declared requirement rules whose YAML type resolves to a shipped requirement class that overrides at least one validation hook in Eikogram::SvgConform::Requirements.",
      "fixture_pass_percent" => "Percentage of the profile's validation fixtures in spec/fixtures/profiles that receive the expected verdict: a valid fixture validates with no errors, an invalid fixture validates with at least one error. Null when the profile ships no fixture corpus.",
      "svg2_delta_percent" => "Percentage of in-scope SVG 2 Candidate Recommendation (6 October 2026) Appendix K.2 feature deltas the profile addresses, excluding deltas marked out_of_scope. A delta is addressed when its recorded checks pass against the live validator.",
    }
  end

  def measure(name)
    profile = Eikogram::SvgConform::Profiles.get(name)
    rules = requirement_rules(profile)
    registered = rules.count { |type| registered_validator?(type) }
    fixtures = fixture_measure(name, profile)
    deltas = delta_measure(name, profile)
    {
      "profile" => name,
      "description" => profile.description,
      "specification" => profile.specification_uri,
      "rules" => rules.size,
      "registered" => registered,
      "registered_percent" => percent(registered, rules.size),
      "fixtures" => fixtures,
      "svg2_deltas" => deltas,
    }
  end

  def requirement_rules(profile)
    Array(profile.requirements).flat_map do |requirement|
      categories = requirement.respond_to?(:categories) ? Array(requirement.categories) : []
      categories.empty? ? [requirement.type] : categories.map { requirement.type }
    end
  end

  def registered_validator?(type)
    class_name = Eikogram::SvgConform::Profile::REQUIREMENTS_CLASS_MAP[type]
    return false unless class_name

    klass = Object.const_get(class_name)
    return false unless klass <= Eikogram::SvgConform::Requirements::BaseRequirement

    VALIDATION_HOOKS.any? do |hook|
      klass.instance_method(hook).owner != Eikogram::SvgConform::Requirements::BaseRequirement
    rescue NameError
      false
    end
  rescue NameError
    false
  end

  def fixture_measure(name, profile)
    root = File.join(FIXTURES, name)
    return nil unless File.directory?(root)

    passed = 0
    total = 0
    { "valid" => true, "invalid" => false }.each do |kind, expected_valid|
      Dir.glob(File.join(root, kind, "*.svg")).each do |path|
        total += 1
        passed += 1 if fixture_passes?(path, profile, expected_valid)
      end
    end
    return nil if total.zero?

    { "total" => total, "passed" => passed, "percent" => percent(passed, total) }
  end

  def fixture_passes?(path, profile, expected_valid)
    result = Eikogram::SvgConform::SaxDocument.from_file(path).validate_with_profile(profile)
    result.errors.empty? == expected_valid
  rescue StandardError
    false
  end

  def delta_measure(name, profile)
    deltas = deltas_file.fetch("deltas")
    in_scope = 0
    addressed = 0
    deltas.each_value do |delta|
      entry = delta.fetch("profiles").fetch(name)
      next if entry == "out_of_scope"

      in_scope += 1
      addressed += 1 if addressed_delta?(delta, entry, profile)
    end
    { "in_scope" => in_scope, "addressed" => addressed, "percent" => percent(addressed, in_scope) }
  end

  def deltas_file
    @deltas_file ||= Eikogram::SvgConform::YamlIO.safe_load_file(DELTAS)
  end

  def addressed_delta?(delta, entry, profile)
    return false unless entry.is_a?(Hash) && entry["status"] == "addressed"

    checks = entry["checks"]
    return false unless checks.is_a?(Array) && !checks.empty?

    checks.all? { |check| check_passes?(delta, check, profile) } &&
      Array(entry["accepted_examples"]).all? { |example| accepts?(delta, example, profile) }
  end

  def check_passes?(delta, check, profile)
    requirement_id = check.fetch("requirement_id")
    diagnostic_id = check["diagnostic_id"] || requirement_id
    requirement = profile.requirements.find { |item| item.id == requirement_id }
    return false unless requirement

    if diagnostic_id != requirement_id
      categories = requirement.respond_to?(:categories) ? Array(requirement.categories) : []
      return false unless categories.map(&:id).include?(diagnostic_id)
    end

    xml = delta.fetch("examples").fetch(check.fetch("example"))
    errors = validate_sample(xml, profile)
    errors.any? do |error|
      error.requirement_id == diagnostic_id &&
        error.message.include?(check.fetch("message"))
    end
  rescue StandardError
    false
  end

  def accepts?(delta, example, profile)
    validate_sample(delta.fetch("examples").fetch(example), profile).empty?
  rescue StandardError
    false
  end

  def validate_sample(xml, profile)
    Eikogram::SvgConform::SaxDocument.from_content(xml)
      .validate_with_profile(profile).errors
  end

  def percent(part, whole)
    return 0.0 if whole.zero?

    (100.0 * part / whole).round(1)
  end

  def canonical(value)
    case value
    when Hash then value.keys.sort.to_h { |key| [key, canonical(value[key])] }
    when Array then value.map { |item| canonical(item) }
    else value
    end
  end

  def json
    @json ||= "#{JSON.pretty_generate(canonical(build))}\n"
  end
end

if $PROGRAM_NAME == __FILE__
  File.write(ARGV.fetch(0), ConformanceMetrics.json) if ARGV[0]
  puts ConformanceMetrics.json unless ARGV[0]
end
