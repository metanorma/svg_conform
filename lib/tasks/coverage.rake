# frozen_string_literal: true

require "fileutils"

module Eikogram
  module SvgConform
    # Measure fixture coverage with the same element counters as batch validation.
    module CoverageMeasured
      def self.report(root = "spec/fixtures")
        fixtures = Dir.glob("**/*.[sS][vV][gG]", File::FNM_DOTMATCH, base: root)
        fuzz, inputs = fixtures.partition { |path| path.split("/").include?("fuzz") }
        paths = inputs.map { |path| File.join(root, path) }
        profiles = Profiles::PROFILE_NAMES.sort.to_h do |name|
          [name.to_s, measure(Profiles.get(name), paths)]
        end
        YamlIO.dump({ "version" => VERSION, "fuzz_skipped" => fuzz.size, "profiles" => profiles })
      end

      def self.measure(profile, paths)
        validator = Validator.new(mode: :sax)
        batch = BatchReport.new
        failures = 0
        paths.each do |path|
          result = validator.validate_file(path, profile: profile)
          if result.errors.any? { |error| error.requirement_id == "parse_error" }
            failures += 1
            next
          end

          file = FileResult.new
          file.coverage = result.coverage
          batch.files << file
        end
        batch.calculate_statistics
        { "files_read" => paths.size, "parse_failures" => failures,
          "elements" => batch.coverage&.fetch("counts") || {} }
      end
      private_class_method :measure
    end
  end
end

namespace :coverage do
  path = "data/coverage/profiles.yml"
  measured_path = "data/coverage/measured.yml"

  desc "Write the coverage report for all shipped profiles"
  task :write do
    require_relative "../eikogram/svg_conform"

    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, Eikogram::SvgConform::CoverageMatrix.report)
  end

  desc "Measure SAX element coverage across the SVG fixtures"
  task :measure do
    require_relative "../eikogram/svg_conform"

    FileUtils.mkdir_p(File.dirname(measured_path))
    File.binwrite(measured_path, Eikogram::SvgConform::CoverageMeasured.report)
  end

  desc "Check that both committed coverage reports are current"
  task :check do
    require_relative "../eikogram/svg_conform"

    report = Eikogram::SvgConform::CoverageMatrix.report
    unless File.file?(path) && File.binread(path) == report
      abort "#{path} is missing or stale. Run bundle exec rake coverage:write."
    end

    measured = Eikogram::SvgConform::CoverageMeasured.report
    unless File.file?(measured_path) && File.read(measured_path, universal_newline: true) == measured
      abort "#{measured_path} is missing or stale. Run bundle exec rake coverage:measure."
    end
  end
end
