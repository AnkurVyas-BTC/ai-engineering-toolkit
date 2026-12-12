# frozen_string_literal: true

require "bundler"
require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "../lib/plain_environment"

class TestCase < Minitest::Test
  # Every test works in a folder of its own and mostly waits for other programs.
  parallelize_me!

  ROOT = File.expand_path("..", __dir__)
  PLUGIN = File.join(ROOT, "plugins/prove-it")

  Run = Data.define(:output, :error, :status) do
    def lines = output.lines(chomp: true)
  end

  # Names a test with a sentence, the way Rails does.
  def self.test(name, &)
    method = :"test_#{name.gsub(/\s+/, '_')}"
    raise ArgumentError, "Two tests are called #{name.inspect}" if method_defined?(method, false)

    define_method(method, &)
  end

  def teardown = FileUtils.rm_rf(folder)
  def folder = @folder ||= File.realpath(Dir.mktmpdir)

  # Runs a skill's script as Claude would: as a separate program, in a folder.
  # Gems are switched off, to prove that the scripts do not need any. Only csv is
  # a gem, from Ruby 3.4 on.
  def check(skill, script, *, stdin: "", in_folder: folder, ruby: RbConfig.ruby, gems: false, env: {})
    path = File.join(PLUGIN, "skills", skill, "scripts", script)
    options = gems ? ["-w"] : ["-w", "--disable-gems"]
    output, error, status = Open3.capture3(PLAIN_ENVIRONMENT.merge(env), ruby, *options, path, *,
                                           stdin_data: stdin, chdir: in_folder, unsetenv_others: true)
    Run.new(output: output.force_encoding("UTF-8"), error: error.force_encoding("UTF-8"), status: status.exitstatus)
  end

  def write(path, text = "")
    full = File.join(folder, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, text)
  end

  def git(*)
    output, status = Open3.capture2e(PLAIN_ENVIRONMENT, "git", *, chdir: folder, unsetenv_others: true)
    raise output unless status.success?

    output
  end

  def assert_includes_all(text, *parts)
    parts.each { |part| assert_includes text, part }
  end
end
