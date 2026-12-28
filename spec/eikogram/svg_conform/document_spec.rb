# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe Eikogram::SvgConform::Document do
  let(:svg) { %(<svg xmlns="http://www.w3.org/2000/svg"><rect width="1" height="1"/></svg>) }

  # Loading the parser stack stats for its own reasons, so measure the
  # constructor on its own: the first document warms every autoload.
  before { described_class.from_content(svg) }

  # Every File.exist? call made while the block runs.
  def file_exist_checks_during(&)
    checks = []
    trace = TracePoint.new(:c_call) do |event|
      checks << event.self if event.method_id == :exist? && event.self.equal?(File)
    end
    trace.enable(&)
    checks
  end

  describe "choosing between a path and inline content" do
    it "reads the document at a filesystem path" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "a.svg")
        File.write(path, svg)

        document = described_class.new(path)

        expect(document.file_path).to eq(path)
        expect(document.source).to eq(svg)
      end
    end

    it "does not stat inline SVG markup as a path" do
      document = nil
      checks = file_exist_checks_during { document = described_class.from_content(svg) }

      expect(checks).to be_empty
      expect(document.file_path).to be_nil
      expect(document.source).to eq(svg)
    end

    it "does not stat an inline document longer than any path" do
      # Larger than any filesystem accepts as a name: the Windows stat path
      # allocates a UTF-16 copy and a tmp buffer of twice this size for it.
      big_svg = %(<svg xmlns="http://www.w3.org/2000/svg">#{'<rect width="1" height="1"/>' * 2_000}</svg>)

      document = nil
      checks = file_exist_checks_during { document = described_class.from_content(big_svg) }

      expect(checks).to be_empty
      expect(document.file_path).to be_nil
      expect(document.source).to eq(big_svg)
    end

    it "does not stat oversized non-markup input either" do
      not_markup = "a" * 40_000

      checks = file_exist_checks_during do
        expect { described_class.from_content(not_markup) }
          .to raise_error(Eikogram::SvgConform::ParseError)
      end

      expect(checks).to be_empty
    end

    it "keeps raising for a NUL byte in inline content" do
      expect { described_class.from_content("#{svg}\0") }
        .to raise_error(Eikogram::SvgConform::ParseError,
                        "SVG input contains a NUL byte")
    end
  end
end
