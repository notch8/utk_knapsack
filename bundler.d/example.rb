# frozen_string_literal: true
# see https://github.com/kbrock/bundler-inject/tree/gem_path

# specify one or more ruby files in this directory to be injected into bundler
# you can use `gem` to add new gems, `override_gem` to change an existing gem
# or `ensure_gem` to make sure a gem is there w/o worrying about if it is an
# override or not
# OVERRIDE Bulkrax 10.0.1 Gemfile source: pins a main commit with the 10.0.3 fixes plus import fixes the 10.0 releases lack.
#   Remove once hyrax-webapp's Gemfile.lock has a Bulkrax release that includes this commit.
override_gem "bulkrax", github: "samvera/bulkrax", ref: "45e8b85ff94cc5d074ea2a262b24fcee16ceca91"
# 3.2 builds a flexible record's manifest metadata from its profile (hyrax-webapp's ~> 3.1 locks 3.1.1)
override_gem "iiif_print", "3.3.0"
override_gem "rails", ">= 7.2.3.2"
