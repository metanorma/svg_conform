# frozen_string_literal: true

require "leptris"
require_relative "sax_entity_guard"
require_relative "sax_validation_handler"

module Eikogram
  module SvgConform
    # SAX-based document for streaming validation
    # Provides high-performance validation for large SVG files
    # without loading entire DOM tree into memory
    class SaxDocument
      attr_reader :file_path, :content

      def self.from_file(file_path)
        new(File.read(file_path), file_path)
      end

      def self.from_content(content, source_serialized: false)
        new(content, nil, source_serialized: source_serialized)
      end

      def initialize(content, file_path = nil, source_serialized: false)
        @content = content
        @file_path = file_path
        @source_serialized = source_serialized
      end

      # Validate using SAX streaming parser
      def validate_with_profile(profile)
        handler = SaxValidationHandler.new(
          profile, source: @content, source_path: @file_path,
                   source_serialized: @source_serialized
        )

        # The native SAX parser is fed raw bytes; whether invalid UTF-8 raises
        # from its callbacks is Ruby-version dependent (Ruby 4.1 parses it
        # silently). Reject it here so every Ruby reports the same parse error.
        if @content.is_a?(String) && !@content.valid_encoding?
          handler.add_parse_error(
            ArgumentError.new("invalid byte sequence in #{@content.encoding}"),
          )
          return handler.result
        end

        begin
          input = SaxEntityGuard.prepare(@content)
          Leptris::XML::SAX::Parser.new(handler).parse(input)
        rescue StandardError => e
          # Handle parse errors
          handler.add_parse_error(e)
        end

        handler.result
      end

      # For compatibility - convert to DOM when needed
      def to_dom
        Document.from_content(@content)
      end
    end
  end
end
