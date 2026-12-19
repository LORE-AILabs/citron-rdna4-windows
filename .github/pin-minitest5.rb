# Ruby 4.0 bundles Minitest 6, which moved mocks and stubs out to their own
# gem. Installing Minitest 5 alongside it is not enough, because RubyGems
# still activates the newest version and the prompt cache fixtures then fail
# on a missing Object#stub. Pinning here restores the environment those
# fixtures were written for, without editing upstream tests in this fork.
gem 'minitest', '~> 5.0'
