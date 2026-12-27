# frozen_string_literal: true

require "moxml"
require "leptris" if defined?(Leptris)

module Eikogram
  module SvgConform
    # Wrapper around Moxml document for SVG validation
    class Document
      attr_reader :file_path, :moxml_document

      # Original input text; a serialization when built via from_node
      def source
        @content
      end

      # True when #source was serialized from a node, not the original input
      def source_serialized?
        @source_serialized ? true : false
      end

      # Opening bytes of inline SVG: an optional UTF-8 BOM and blanks, then
      # markup. Matched against a short prefix, never a copy of the input.
      MARKUP_HEAD = /\A(?:\xEF\xBB\xBF)?[ \t\r\n]*</n

      # The longest input that can still name a file on any platform.
      PATH_BYTES_MAX = 32_768

      # Each byte of a candidate path is copied into a UTF-16 buffer by the
      # Windows stat path, so only a short prefix decides "markup or path".
      MARKUP_HEAD_BYTES = 64

      private_constant :MARKUP_HEAD, :PATH_BYTES_MAX, :MARKUP_HEAD_BYTES

      def initialize(content_or_path)
        candidate = content_or_path.to_s
        if candidate.b.include?("\0")
          raise ParseError, "SVG input contains a NUL byte"
        end

        if path_input?(candidate) && File.exist?(candidate)
          @file_path = content_or_path
          @content = File.read(@file_path)
        else
          @file_path = nil
          @content = content_or_path
        end

        @xpath_cache = {}
        parse_document
      end

      def self.from_file(file_path)
        new(file_path)
      end

      def self.from_content(content)
        new(content)
      end

      # Create Document from an already-parsed node (leptris or Moxml)
      # Avoids re-parsing when input is already a DOM object
      def self.from_node(node)
        doc = allocate
        doc.instance_variable_set(:@source_serialized, true)
        doc.instance_variable_set(:@file_path, nil)
        doc.instance_variable_set(:@xpath_cache, {})

        # Convert node to Moxml document
        if node.respond_to?(:to_xml) && node.class.name.start_with?("Moxml")
          # Already a Moxml node, wrap it
          doc.instance_variable_set(:@content, node.to_xml)
          doc.instance_variable_set(:@moxml_document,
                                    node.is_a?(Moxml::Document) ? node : wrap_moxml_element(node))
        elsif defined?(Leptris) && node.is_a?(Leptris::XML::Node)
          # leptris node - must serialize to convert to Moxml
          # This is unavoidable due to different DOM implementations
          xml_string = node.to_xml
          doc.instance_variable_set(:@content, xml_string)
          doc.send(:parse_document)
        else
          raise ArgumentError,
                "Invalid input type: #{node.class}. Expected Moxml or leptris DOM node."
        end

        doc
      end

      def self.wrap_moxml_element(element)
        # If it's an element, we need to wrap it in a document
        # For now, parse its XML representation
        context = Moxml.new
        context.parse(element.to_xml)
      end

      def root
        @moxml_document.root
      end

      def elements
        @moxml_document.elements
      end

      def xpath(path, namespaces = {})
        # No memoization: cached node sets go stale the moment any
        # remediation mutates the tree, and validation then reads
        # pre-remediation state (watch: style promotions silently
        # "not applied" on revalidation).
        @moxml_document.xpath(path, namespaces)
      end

      def traverse(&)
        return unless root

        # Collect every node before yielding any of them: a block may mutate
        # the tree while it runs (a remediation assigning text on a style
        # element), and walking a tree that changes under the walk loops
        # forever on the current adapter.
        nodes = []
        collect_nodes(root, nodes)
        nodes.each(&)
      end

      def svg_elements
        # Handle both default namespace and prefixed namespace
        if has_svg_namespace_prefix?
          xpath("//svg:*", { "svg" => "http://www.w3.org/2000/svg" }).select { |node| node.respond_to?(:name) }
        else
          xpath("//*[namespace-uri()='http://www.w3.org/2000/svg']").select { |node| node.respond_to?(:name) }
        end
      end

      def to_xml
        # Always generate from current moxml_document state
        # This ensures modifications are reflected in the output
        xml = @moxml_document.to_xml

        # Clean up unused namespace declarations if marked by remediations
        if instance_variable_defined?(:@unused_namespace_prefixes)
          prefixes = @unused_namespace_prefixes
          if prefixes && !prefixes.empty?
            xml = remove_namespace_declarations(xml,
                                                prefixes)
          end
          # Clear the marker after cleanup
          remove_instance_variable(:@unused_namespace_prefixes)
        end

        xml
      end

      def remove_namespace_declarations(xml, prefixes)
        # Remove xmlns:prefix="uri" declarations from the XML string
        # This works around Moxml's inability to remove namespace declarations
        prefixes.reduce(xml) do |result, prefix|
          # Match xmlns:prefix="..." with various quote styles and surrounding whitespace
          # The pattern matches: xmlns:prefix="uri" or xmlns:prefix='uri'
          # It captures leading whitespace to remove it too
          result.gsub(%r{\s+xmlns:#{prefix}=["'][^"']*["']}, "")
        end
      end

      def dup
        Document.from_content(to_xml)
      end

      def clear_cache
        @xpath_cache.clear
      end

      def valid_xml?
        !@moxml_document.nil?
      rescue StandardError
        false
      end

      def namespace_uri
        root&.namespace&.uri
      end

      def svg_namespace?
        namespace_uri == "http://www.w3.org/2000/svg"
      end

      def has_svg_namespace_prefix?
        # Check the current document state, not cached content
        xml = @moxml_document.to_xml
        xml.include?("xmlns:svg=") || xml.include?("svg:")
      end

      def has_viewbox?
        root&.attribute("viewBox")
      end

      def viewbox
        root&.attribute("viewBox")&.value
      end

      def width
        root&.attribute("width")&.value
      end

      def height
        root&.attribute("height")&.value
      end

      def version
        root&.attribute("version")&.value
      end

      # Find all elements with a specific name
      def find_elements(name)
        if has_svg_namespace_prefix?
          xpath("//svg:#{name}", { "svg" => "http://www.w3.org/2000/svg" })
        else
          xpath("//#{name}[namespace-uri()='http://www.w3.org/2000/svg']")
        end
      end

      # Find all elements with style attributes
      def elements_with_style
        xpath("//*[@style]")
      end

      # Find all elements with specific attributes
      def elements_with_attribute(attr_name)
        xpath("//*[@#{attr_name}]")
      end

      # Get all unique element names in the document
      def element_names
        svg_elements.map(&:name).uniq.sort
      end

      # Get all unique attribute names in the document
      def attribute_names
        attributes = []
        traverse do |node|
          attributes.concat(node.attributes.keys) if node.respond_to?(:attributes)
        end
        attributes.uniq.sort
      end

      # Check if document contains external references
      def has_external_references?
        # Check for external stylesheets
        link_elements = if has_svg_namespace_prefix?
                          xpath('//svg:link[@rel="stylesheet"]',
                                { "svg" => "http://www.w3.org/2000/svg" })
                        else
                          xpath('//link[@rel="stylesheet"][namespace-uri()="http://www.w3.org/2000/svg"]')
                        end
        return true if link_elements.any?

        # Check for @import in style elements
        style_elements = if has_svg_namespace_prefix?
                           xpath("//svg:style",
                                 { "svg" => "http://www.w3.org/2000/svg" })
                         else
                           xpath("//style[namespace-uri()='http://www.w3.org/2000/svg']")
                         end

        style_elements.each do |style|
          content = style.text
          return true if content&.include?("@import")
        end

        # Check for external references in style attributes
        elements_with_style.each do |element|
          style_value = element.attribute("style")&.value
          return true if style_value&.include?("url(")
        end

        false
      end

      private

      # True when the input can name a file. Inline SVG is markup and a
      # document is never a path, so it is not stat'ed: every Document.new
      # paid a filesystem probe with the whole document, and on Windows the
      # stat path allocates a UTF-16 copy plus a tmp buffer of twice the
      # input size for it — where the Ruby 4.0 VM aborted
      # (eikogram/eikogram-svg-conform#196).
      def path_input?(string)
        return false if string.bytesize > PATH_BYTES_MAX

        head = string.byteslice(0, MARKUP_HEAD_BYTES)
        !head.b.match?(MARKUP_HEAD)
      end

      def parse_document
        if @content.is_a?(String) && !@content.valid_encoding?
          raise ParseError, "SVG input has invalid #{@content.encoding} encoding"
        end

        begin
          # Create a Moxml context and parse the document. The adapter
          # is leptris (the stack engine); re-verify the attribute-
          # traversal segfault (leptris#1712) on every leptris bump —
          # this gem's remediation passes are exactly that workload.
          context = Moxml.new(:leptris)
          @moxml_document = context.parse(@content)
        rescue StandardError => e
          raise ParseError, "Failed to parse SVG document: #{e.message}"
        end

        raise ParseError, "Document could not be parsed" unless @moxml_document

        raise ParseError, "Document has no root element" unless root

        # Check if root element is SVG (handle both namespaced and non-namespaced)
        root_name = root.name
        root_namespace = root.namespace&.uri

        # Accept if element name is "svg" regardless of namespace
        # or if it's in the SVG namespace
        return if root_name == "svg" || root_namespace == "http://www.w3.org/2000/svg"

        raise ParseError, "Root element must be 'svg', found '#{root_name}'"
      end

      def collect_nodes(node, nodes)
        nodes << node
        return unless node.respond_to?(:children)

        node.children.to_a.each do |child|
          collect_nodes(child, nodes)
        end
      end
    end
  end
end
