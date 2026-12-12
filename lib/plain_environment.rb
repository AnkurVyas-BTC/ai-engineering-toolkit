# frozen_string_literal: true

require "bundler"

# For running the scripts as someone else would: without this repo's gems, and
# without git settings that are only on this computer.
PLAIN_ENVIRONMENT = Bundler.unbundled_env.except("GEM_HOME", "GEM_PATH", "RUBYOPT", "RUBYLIB").merge(
  "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1"
).freeze
