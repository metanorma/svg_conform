# frozen_string_literal: true

require "fileutils"

namespace :coverage do
  path = "data/coverage/profiles.yml"

  desc "Write the coverage report for all shipped profiles"
  task :write do
    require_relative "../eikogram/svg_conform"

    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, Eikogram::SvgConform::CoverageMatrix.report)
  end

  desc "Check that the committed coverage report is current"
  task :check do
    require_relative "../eikogram/svg_conform"

    report = Eikogram::SvgConform::CoverageMatrix.report
    unless File.file?(path) && File.binread(path) == report
      abort "#{path} is missing or stale. Run bundle exec rake coverage:write."
    end
  end
end
