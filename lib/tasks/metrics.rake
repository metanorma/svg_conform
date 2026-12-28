# frozen_string_literal: true

namespace :conformance do
  desc "Regenerate data/conformance_metrics.json from the shipped profiles"
  task :metrics do
    ruby "script/conformance_metrics.rb", "data/conformance_metrics.json"
  end
end
