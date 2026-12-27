# frozen_string_literal: true

require "spec_helper"

# The context architecture. GLOBAL READ-ONLY content — whether the optional
# lens_core renderer is installed, the packaged terminal theme, the shipped
# profile names — is built once, deep-frozen with Ractor.make_shareable and
# shared with every Ractor. CONTEXT content — the profile and compile caches a
# Ractor builds for itself — is per Ractor and never shared.
#
# A Ractor.new block cannot reference the example context, so the gem's
# constants are spelled out inside the blocks.
# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "Eikogram::SvgConform context architecture" do
  # Ruby < 3.4 raises Ractor::UnsafeError when a worker Ractor autoloads a
  # constant, so the constants the worker blocks name are loaded in the main
  # Ractor first.
  # rubocop:disable-next RSpec/BeforeAfterAll
  before(:all) do
    Eikogram::SvgConform.lens_core_available?
    Eikogram::SvgConform::TerminalTheme.default
    Eikogram::SvgConform::Profiles.list
    Eikogram::SvgConform::Requirements::AllowedElementsRequirement
      .configuration_validation_cache
  end

  describe "lens_core availability (GLOBAL READ-ONLY)" do
    it "answers from a shareable constant, with no class memo left" do
      expect(Eikogram::SvgConform.instance_variables).to be_empty
      expect(Eikogram::SvgConform::LENS_CORE_AVAILABLE)
        .to eq(Eikogram::SvgConform.lens_core_available?)
    end

    it "gives a worker Ractor the answer the main Ractor published",
       skip: RACTOR_WORKER_SKIP do
      answer = ractor_result(Ractor.new do
        Eikogram::SvgConform.lens_core_available?
      end)

      expect(answer).to eq(Eikogram::SvgConform.lens_core_available?)
    end
  end

  describe "terminal theme (GLOBAL READ-ONLY)" do
    it "publishes the default theme deep-frozen and shareable" do
      theme = Eikogram::SvgConform::TerminalTheme.default

      expect(theme).to be_frozen
      expect(Ractor.shareable?(theme)).to be(true)
      expect(theme.colors).to be_frozen
      expect(theme.emojis).to be_frozen
      expect(Eikogram::SvgConform::TerminalTheme::DEFAULT).to be(theme)
      expect(Eikogram::SvgConform::TerminalTheme.instance_variables).to be_empty
    end

    it "gives a worker Ractor the theme the main Ractor published",
       skip: RACTOR_WORKER_SKIP do
      result = ractor_result(Ractor.new do
        theme = Eikogram::SvgConform::TerminalTheme.default
        [theme.object_id, theme.color_for_level(:excellent),
         theme.level_emoji(:good)]
      end)

      expect(result[0]).to eq(Eikogram::SvgConform::TerminalTheme.default.object_id)
      expect(result[1]).to eq(:green)
      expect(result[2]).to eq(Eikogram::SvgConform::TerminalTheme.default.level_emoji(:good))
    end
  end

  describe "profile registry" do
    it "shares the profile names with a worker Ractor",
       skip: RACTOR_WORKER_SKIP do
      names = ractor_result(Ractor.new { Eikogram::SvgConform::Profiles.list })

      expect(names).to eq(Eikogram::SvgConform::Profiles::PROFILE_NAMES.map(&:to_s))
    end

    it "keeps the profile and requirement caches per Ractor (CONTEXT)",
       skip: RACTOR_WORKER_SKIP do
      ids = ractor_result(Ractor.new do
        [Eikogram::SvgConform::Profiles.cache.object_id,
         Eikogram::SvgConform::Requirements::AllowedElementsRequirement
           .configuration_validation_cache.object_id]
      end)

      expect(ids[0]).not_to eq(Eikogram::SvgConform::Profiles.cache.object_id)
      expect(ids[1]).not_to eq(
        Eikogram::SvgConform::Requirements::AllowedElementsRequirement
          .configuration_validation_cache.object_id,
      )
    end
  end

  # Two boundaries live outside this gem, so no example drives them in a
  # worker here: loading a profile in a worker Ractor fails inside the
  # YAML -> model step (lutaml raises Lutaml::Model::InvalidFormatError
  # there), and rendering a quality report in a worker Ractor fails on
  # Rainbow's own class ivar memo (Rainbow.global raises
  # Ractor::IsolationError). Running either in a worker also poisons the
  # rest of this suite: every later document parse reports a parse error.
end
