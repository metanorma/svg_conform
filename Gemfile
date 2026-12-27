# frozen_string_literal: true

source "https://rubygems.org"

# Specify your gem's dependencies in eikogram-svg-conform.gemspec
gemspec

gem "canon", "~>0.1.10"
# EXPERIMENT ONLY (eikogram/eikogram-svg-conform#196): the dependency set the
# 2026-12-26 Windows Ruby 4.0 abort run resolved (lutaml 0.12.48).
gem "leptris", "= 1.10.14.0"
gem "lutaml", "= 0.12.48" # the renamed lutaml-model (lutaml/lutaml v0.12.x)
gem "moxml", "~> 0.6.0"
gem "nokogiri", "= 1.19.8"
# lens_core is optional at runtime (#121); development and CI use coverage support from main.
gem "lens_core", git: "https://github.com/claricle/lens_core.git",
                 ref: "e2cfdc9cf8f110945e15fc7c896cd8a7810843fb"
gem "openssl", "~> 3.0"
gem "rake"
gem "rspec"
gem "rubocop"
gem "rubocop-performance"
gem "rubocop-rake"
gem "rubocop-rspec"
