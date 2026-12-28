# frozen_string_literal: true

module Eikogram
  module SvgConform
    # Declared coverage for individual profiles and the release snapshot.
    module CoverageMatrix
      def self.build(requirements)
        Array(requirements).to_h do |requirement|
          [requirement.id, { type: requirement.type, coverage: requirement.coverage }]
        end
      end

      def self.summary(profile)
        counters(profile.coverage_matrix)
      end

      def self.report
        profiles = Profiles::PROFILE_NAMES.sort.to_h do |name|
          path = File.join(Profile::PROFILES_DIR, "#{name}.yml")
          matrix = Profile.load_from_file(path).coverage_matrix
          summary = counters(matrix).transform_keys(&:to_s)
          [name.to_s, { "summary" => summary, "matrix" => report_matrix(matrix) }]
        end

        YamlIO.dump({ "version" => VERSION, "profiles" => profiles })
      end

      def self.report_matrix(matrix)
        matrix.sort.to_h do |id, entry|
          # Shared arrays (e.g. ID references) would emit cross-profile YAML aliases.
          coverage = entry.fetch(:coverage).to_h { |key, value| [key.to_s, value.dup] }
          [id.to_s, { "type" => entry.fetch(:type), "coverage" => coverage }]
        end
      end
      private_class_method :report_matrix

      def self.counters(matrix)
        declarations = matrix.values.map { |entry| entry.fetch(:coverage) }
        covered = declarations.count do |coverage|
          coverage[:elements].any? || coverage[:attributes].any? ||
            coverage[:attribute_patterns].any?
        end

        {
          requirements: declarations.size,
          covered_requirements: covered,
          document_scope: declarations.size - covered,
          elements: declarations.flat_map { |c| c.fetch(:elements) }.uniq.size,
          attributes: declarations.flat_map { |c| c.fetch(:attributes) }.uniq.size,
          attribute_patterns: declarations.flat_map { |c| c.fetch(:attribute_patterns) }.uniq.size,
        }
      end
      private_class_method :counters
    end
  end
end
