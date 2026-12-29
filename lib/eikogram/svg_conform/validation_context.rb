# frozen_string_literal: true

require "set"
require_relative "document_analyzer"
require_relative "errors/validation_issue"
require_relative "errors/validation_notice"
require_relative "validation/error_tracker"
require_relative "validation/structural_invalidity_tracker"
require_relative "validation/node_id_manager"
require_relative "validation/tracker_factory"

module Eikogram
  module SvgConform
    # Context object passed to requirements during validation
    #
    # The ValidationContext serves as the central state management object
    # during SVG validation. It tracks errors, warnings, structural issues,
    # and provides helper methods for requirements to report issues.
    #
    # == Architecture
    #
    # ValidationContext delegates to specialized tracker classes:
    # - ErrorTracker: tracks errors, warnings, and notices
    # - StructuralInvalidityTracker: tracks structurally invalid nodes
    # - NodeIdManager: handles node ID generation for both SAX and DOM modes
    # - ReferenceManifest: tracks ID definitions and references
    # - State Registry: manages requirement-specific state for deferred validation
    #
    # == Validation modes
    #
    # === DOM validation (remediation mode)
    #
    #   context = ValidationContext.new(document, profile)
    #   requirement.validate_document(document, context)
    #
    # === SAX validation (streaming mode)
    #
    #   context = ValidationContext.new(nil, profile)
    #   requirement.validate_sax_element(element, context)
    #
    # == State management for deferred validation
    #
    # Requirements that need deferred validation (collecting data during SAX parsing
    # and validating at document end) use requirement-specific State classes:
    #
    #   class MyRequirement < BaseRequirement
    #     class State
    #       attr_accessor :collected_items
    #
    #       def initialize
    #         @collected_items = []
    #       end
    #     end
    #
    #     def collect_sax_data(element, context)
    #       state = context.state_for(self)
    #       state.collected_items << extract_from(element)
    #     end
    #
    #     def validate_sax_complete(context)
    #       state = context.state_for(self)
    #       # Validate state.collected_items
    #     end
    #   end
    #
    # The +state_for+ method:
    # - Returns a State instance specific to the requirement class
    # - Creates the State instance on first access (lazy initialization)
    # - Maintains one State instance per requirement class per validation
    # - Prevents state pollution when reusing profiles across validations
    #
    # Each validation gets a fresh ValidationContext with a fresh state registry,
    # ensuring that reusing the same Profile for multiple validations doesn't leak
    # state between validations.
    #
    # == Error reporting
    #
    #   context.add_error(
    #     requirement_id: id,
    #     message: "Element not allowed",
    #     node: node,
    #     severity: :error,
    #     fix: -> { remove_element(node) }
    #   )
    #
    # == Node ID tracking
    #
    # The context generates unique node IDs for tracking:
    # - SAX mode: uses pre-computed path_id from ElementProxy
    # - DOM mode: uses DocumentAnalyzer with forward-counting algorithm
    #
    # == Structural invalidity
    #
    # Requirements can mark nodes as structurally invalid (e.g., invalid
    # parent-child relationships). Other requirements should skip
    # validation on these nodes since they will be removed during remediation.
    #
    #   context.mark_node_structurally_invalid(node)
    #   context.node_structurally_invalid?(node) # => true
    class ValidationContext
      # The document being validated (nil in SAX mode)
      attr_reader :document

      # Original input text (nil when only a parsed tree was available)
      attr_reader :source

      # File path the source was read from, when known
      attr_reader :source_path

      # The profile containing requirements to validate against
      attr_reader :profile

      # Array of fixes that can be applied
      attr_reader :fixes

      # Reference manifest tracking IDs and references
      attr_reader :reference_manifest, :coverage_tally

      def record_document_elements
        return unless @covered_elements

        document.traverse do |node|
          next unless node.element?

          attributes = node.attributes.to_h { |attr| [attr.qualified_name, attr.value] }
          record_element(node.name, attributes)
        end
      end

      def record_element(name, attributes = {}, element = nil)
        return unless @covered_elements

        @coverage_tally ||= LensCore::Coverage::Tally.new(unit: "element")
        @coverage_tally.seen(name)
        return unless covered_element?(name, element) ||
          attributes.each_key.any? { |attribute| covered_attribute?(name, attribute) } ||
          @id_reference_rules.any? { |rule| rule.covers_attributes?(attributes) }

        @coverage_tally.checked(name)
      end

      # Delegate error tracking methods to ErrorTracker
      def errors
        @error_tracker.errors
      end

      def warnings
        @error_tracker.warnings
      end

      def validity_errors
        @error_tracker.validity_errors
      end

      def infos
        @error_tracker.infos
      end

      def initialize(document, profile, source: nil, source_path: nil,
                     source_serialized: false)
        @document = document
        @profile = profile
        @source = source
        @source_path = source_path
        @source_serialized = source_serialized

        # Use TrackerFactory to create all tracker instances
        trackers = Validation::TrackerFactory.create_all_trackers(document)
        @error_tracker = trackers[:error_tracker]
        @node_id_manager = trackers[:node_id_manager]
        @structural_invalidity_tracker = trackers[:structural_invalidity_tracker]
        @reference_manifest = trackers[:reference_manifest]

        @fixes = []
        @state_registry = {} # Maps requirement class => state instance
        prepare_element_coverage if defined?(LensCore::Coverage::Tally)
      end

      # Get or create state for a requirement
      # Each requirement gets its own state instance, preventing state pollution
      # True when #source was re-serialized from a parsed tree, so original
      # declaration/doctype/processing instructions cannot be proved.
      def source_serialized?
        @source_serialized ? true : false
      end

      def state_for(requirement)
        @state_registry[requirement.class] ||= requirement.class::State.new
      end

      # Mark a node as structurally invalid (e.g., invalid parent-child relationship)
      # Other requirements should skip attribute validation on these nodes
      # Also marks all descendants as invalid since they'll be removed with the parent
      def mark_node_structurally_invalid(node)
        @structural_invalidity_tracker.mark_node_structurally_invalid(node)
      end

      # Mark all descendants of a node as structurally invalid
      def mark_descendants_invalid(node)
        @structural_invalidity_tracker.mark_descendants_invalid(node)
      end

      # Check if a node is structurally invalid
      def node_structurally_invalid?(node)
        @structural_invalidity_tracker.node_structurally_invalid?(node)
      end

      def add_error(node:, message:, rule: nil, requirement: nil,
  requirement_id: nil, severity: nil, fix: nil, data: {})
        issue = @error_tracker.add_error(
          node: node, message: message, rule: rule, requirement: requirement,
          requirement_id: requirement_id, severity: severity, fix: fix, data: data
        )
        record_element_finding(issue, issue.warning? ? "warning" : "error")
      end

      def add_warning(rule:, node:, message:, fix: nil)
        issue = @error_tracker.add_warning(rule: rule, node: node,
                                           message: message, fix: fix)
        record_element_finding(issue, "warning")
      end

      # Add an informational notice (delegates to ErrorTracker)
      def add_notice(rule:, node:, message:, fix: nil, data: {},
                     requirement_id: nil)
        issue = @error_tracker.add_notice(rule: rule, node: node, message: message,
                                          fix: fix, data: data,
                                          requirement_id: requirement_id)
        record_element_finding(issue, "info")
      end

      def add_fix(fix)
        @fixes << fix
      end

      def has_errors?
        @error_tracker.has_errors?
      end

      def has_warnings?
        @error_tracker.has_warnings?
      end

      def has_fixes?
        !@fixes.empty?
      end

      def issue_count
        @error_tracker.total_error_count + warnings.size
      end

      def fixable_count
        (@error_tracker.errors + @error_tracker.warnings).count(&:fixable?)
      end

      # Register an ID definition
      def register_id(id_value, element_name:, line_number: nil,
  column_number: nil)
        @reference_manifest.register_id(
          id_value,
          element_name: element_name,
          line_number: line_number,
          column_number: column_number,
        )
      end

      # Register a reference
      def register_reference(reference)
        @reference_manifest.register_reference(reference)
      end

      # Check if ID exists in manifest
      def id_defined?(id_value)
        @reference_manifest.id_defined?(id_value)
      end

      # Add notice for external references (not errors)
      def add_external_reference_notice(node:, reference:, message: nil,
                                        requirement_id: nil)
        add_notice(
          rule: nil,
          node: node,
          message: message || "External reference: #{reference.value}",
          data: { reference: reference.to_h },
          requirement_id: requirement_id,
        )
      end

      # Generate a unique identifier for a node based on its path
      # Delegates to NodeIdManager which handles both SAX and DOM modes
      def generate_node_id(node)
        @node_id_manager.generate_node_id(node)
      end

      private

      def covered_element?(name, element)
        return true if @covers_all_elements || @covered_elements.include?(name)
        return true if element && @covered_svg_names&.include?(element.svg_name)
        return false if @covered_local_names.empty?

        @covered_local_names.include?(name.rpartition(":").last)
      end

      def prepare_element_coverage
        @covered_elements = Set.new
        @covered_local_names = Set.new
        @covered_attributes = Set.new
        @covered_local_attributes = Set.new
        @attribute_patterns = []
        @namespace_rules = []
        @id_reference_rules = []

        # The matrix is keyed by ID, which can be missing or shared.
        Array(profile&.requirements).each do |requirement|
          next unless requirement.respond_to?(:coverage)

          coverage = requirement.coverage
          next unless coverage.is_a?(Hash) && coverage[:elements].is_a?(Array)

          elements = coverage[:elements]
          if covers_all_elements?(requirement, elements, coverage[:scope])
            @covers_all_elements = true
            break
          end

          case requirement
          when Requirements::ForbiddenContentRequirement
            @covered_elements.merge(elements)
            if requirement.match_svg_local_names
              @covered_svg_names ||= Set.new
              @covered_svg_names.merge(elements)
            end
          when Requirements::ProcessingFeaturesRequirement, Requirements::ExternalReferencesRequirement
            @covered_local_names.merge(elements)
          else
            @covered_elements.merge(elements)
          end
          prepare_attribute_coverage(requirement, coverage)
        end
      end

      def prepare_attribute_coverage(requirement, coverage)
        if requirement.is_a?(Requirements::InvalidIdReferencesRequirement)
          @id_reference_rules << requirement
          return
        end

        attributes = Array(coverage[:attributes])
        @covered_attributes.merge(attributes)
        # Pattern syntax depends on the rule. CSS properties are covered by style.
        case requirement
        when Requirements::ExternalReferencesRequirement
          # External references match the local name regardless of the XML prefix.
          @covered_local_attributes.merge(attributes)
        when Requirements::ProcessingFeaturesRequirement
          @attribute_patterns.concat(coverage[:attribute_patterns].map { |pattern| Regexp.new(pattern) })
        when Requirements::NamespaceAttributesRequirement
          @namespace_rules << requirement if coverage[:attribute_patterns].any?
        end
      end

      def covered_attribute?(element, name)
        return true if @covered_attributes.include?(name)
        return true if @attribute_patterns.any? { |pattern| pattern.match?(name) }
        return false unless name.include?(":") && !name.start_with?("xmlns:")
        return true if @covered_local_attributes.include?(name.split(":").last)

        @namespace_rules.any? do |rule|
          exempt = rule.exempt_elements
          !exempt.include?(element) && !exempt.include?(element.split(":").last)
        end
      end

      def covers_all_elements?(requirement, elements, scope)
        # An allowlist checks rejected names too. Namespace checks with no
        # element restriction apply to every name.
        requirement.is_a?(Requirements::AllowedElementsRequirement) ||
          (scope == "element-namespace" && elements.empty?) ||
          (requirement.is_a?(Requirements::ForbiddenContentRequirement) && elements.include?("*"))
      end

      def record_element_finding(issue, severity)
        return issue unless @coverage_tally

        node = issue.node
        return issue unless node.is_a?(ElementProxy) || (node.respond_to?(:element?) && node.element?)

        @coverage_tally.record(issue.element_name, severity)
        issue
      end
    end
  end
end
