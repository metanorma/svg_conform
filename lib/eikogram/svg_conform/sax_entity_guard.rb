# frozen_string_literal: true

require "strscan"

module Eikogram
  module SvgConform
    # Check the internal subset before native SAX can allocate replacement
    # strings or deliver an oversized chunk to a characters callback.
    class SaxEntityGuard
      LIMIT = 16 * 1024
      COMMENT_OR_PI = /<!--.*?-->|<\?.*?\?>/m
      MISC = /\s+|#{COMMENT_OR_PI}/
      SUBSET_START = /<!DOCTYPE\s+(?:[^>"'\[]|"[^"]*"|'[^']*')*\[/
      ENTITY = /<!ENTITY\s+([^\s%<>"']+)\s+(?:"([^"]*)"|'([^']*)')\s*>/
      PARAMETER_OR_EXTERNAL = /<!ENTITY\s+(?:%|\S+\s+(?:SYSTEM|PUBLIC)\b)/
      REFERENCE = /&([^\s&;<>#]+);/
      BODY_TOKEN = /#{COMMENT_OR_PI}|<!\[CDATA\[.*?\]\]>|#{REFERENCE}/m

      def self.prepare(source)
        return source unless source.include?("<!ENTITY")

        new(source).prepare
      end

      def initialize(source)
        @source = source
        @scanner = StringScanner.new(source)
        @values = {}
        @sizes = {}
      end

      def prepare
        @scanner.pos = 3 if @source.byteslice(0, 3).b == "\xEF\xBB\xBF".b
        @scanner.skip(/(?:#{MISC})*/o)
        return @source unless @scanner.skip(SUBSET_START)

        start = @scanner.pos
        only_entities = read_subset
        finish = @scanner.pos
        raise ParseError, "Unclosed internal subset" unless @scanner.skip(/\]\s*>/)

        # Older SAX parsers reject even unused Illustrator declarations.
        # Source requirements still inspect the original, unmodified XML.
        if !references_used?(@scanner.rest) && only_entities
          return @source.byteslice(0, start) + @source.byteslice(finish..)
        end

        @source
      end

      private

      def read_subset
        only_entities = true
        until @scanner.eos? || @scanner.check(/\]/)
          next if @scanner.skip(MISC)

          if @scanner.skip(ENTITY)
            @values[@scanner[1]] ||= @scanner[2] || @scanner[3]
          elsif @scanner.check(/<!ENTITY\b/) && !@scanner.check(PARAMETER_OR_EXTERNAL)
            raise ParseError, "Malformed entity declaration"
          elsif @scanner.check(/<!--|<\?/)
            raise ParseError, "Unclosed comment or processing instruction"
          else
            only_entities = false
            @scanner.skip(/"[^"]*"|'[^']*'|[^<"'\]]+/) || @scanner.getch
          end
        end
        only_entities
      end

      def references_used?(body)
        total = 0
        used = false
        body.scan(BODY_TOKEN) do |name,|
          next unless @values.key?(name)

          used = true
          total += expanded_size(name, 0)
          raise ParseError, "Entity expansion limit exceeded" if total > LIMIT
        end
        used
      end

      # Memoize byte counts, never the expanded strings. Bound recursion
      # independently of the native parser, including cyclic declarations.
      def expanded_size(name, depth)
        return @sizes[name] if @sizes.key?(name)
        raise ParseError, "Entity nesting limit exceeded" if depth >= 64

        value = @values.fetch(name)
        size = value.bytesize
        value.scan(REFERENCE) do |child,|
          next unless @values.key?(child)

          size += expanded_size(child, depth + 1) - Regexp.last_match(0).bytesize
        end
        @sizes[name] = [size, LIMIT + 1].min
      end
    end
  end
end
