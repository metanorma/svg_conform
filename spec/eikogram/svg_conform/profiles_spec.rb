# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::SvgConform::Profiles do
  # A Ractor.new block cannot reference the example context, so the constant
  # is spelled out inside the block.
  # rubocop:disable RSpec/DescribedClass
  it "lists profiles and clears the cache in a non-main Ractor",
     skip: RACTOR_WORKER_SKIP do
    available = ractor_result(Ractor.new do
      names = Eikogram::SvgConform::Profiles.available_profiles
      Eikogram::SvgConform::Profiles.clear_cache!
      names.include?(:svg_1_2_rfc)
    end)

    expect(available).to be(true)
  end

  it "keeps the cache per Ractor (class variables are shared class state)",
     skip: RACTOR_WORKER_SKIP do
    described_class.clear_cache!
    main_id = described_class.cache.object_id
    ids = ractor_result(Ractor.new do
      [Eikogram::SvgConform::Profiles.cache.object_id,
       Eikogram::SvgConform::Profiles.cache.object_id]
    end)

    expect(ids[0]).to eq(ids[1])
    expect(ids[0]).not_to eq(main_id)
  end

  # Context: Profile objects are built per Ractor (they memoize during
  # validation); the global read-only content — the source directory and the
  # shipped profile-name table — is frozen and shareable.
  it "freezes the profile source directory and name table so they are shareable" do
    expect(Eikogram::SvgConform::Profile::PROFILES_DIR).to be_frozen
    expect(Ractor.shareable?(Eikogram::SvgConform::Profiles::PROFILE_NAMES)).to be(true)
  end
  # rubocop:enable RSpec/DescribedClass
end
