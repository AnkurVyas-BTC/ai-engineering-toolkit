# frozen_string_literal: true

require "minitest/test_task"
require "rubocop/rake_task"

Minitest::TestTask.create
RuboCop::RakeTask.new

# The push check runs on Ruby 2.6, so RuboCop must not suggest newer Ruby there.
RuboCop::RakeTask.new(:rubocop_old_ruby) do |task|
  task.options = ["--config", ".rubocop_old_ruby.yml"]
  task.patterns = ["plugins/prove-it/skills/check-push/scripts/check_push.rb"]
end

task default: %i[test rubocop rubocop_old_ruby]
