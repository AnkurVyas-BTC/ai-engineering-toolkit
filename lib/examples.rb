# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "plain_environment"

# Runs every check on the example app and compares what it says with
# examples/planted.yml. Used by bin/demo and by the tests.
class Examples
  ROOT = File.expand_path("..", __dir__)
  SKILLS = File.join(ROOT, "plugins/prove-it/skills")

  Result = Data.define(:skill, :finds, :command, :output, :planted, :found, :false_alarms)

  def self.all = YAML.load_file(File.join(ROOT, "examples/planted.yml"))

  def self.run(example)
    output = new(example).output
    lines = output.lines(chomp: true)
    planted = example["planted"]
    Result.new(skill: example["skill"], finds: example["finds"], command: example["command"], output:, planted:,
               found: planted & lines, false_alarms: lines - planted - example.fetch("also", []))
  end

  def initialize(example)
    @skill = example["skill"]
    @command = example["command"]
  end

  def output
    return check(File.join(ROOT, "examples/library")) unless @skill == "check-push"

    Dir.mktmpdir do |folder|
      UnpushedRepo.new(folder).create
      check(folder).gsub(/^\h{7,} /, "COMMIT ")
    end
  end

  private

  def check(folder)
    script, *arguments = @command.split
    path = File.join(SKILLS, @skill, "scripts", script)
    output, = Open3.capture2e(PLAIN_ENVIRONMENT, RbConfig.ruby, path, *arguments, chdir: folder, unsetenv_others: true)
    output.force_encoding("UTF-8")
  end

  # A small repo with problems in its unpushed commits. It is made when needed,
  # so that nothing shaped like a key is ever saved here.
  class UnpushedRepo
    def initialize(folder)
      @folder = folder
    end

    def create
      git "init", "-q", "-b", "main"
      commit "ana@example.com", "loan.rb" => "class Loan; end\n"
      git "update-ref", "refs/remotes/origin/main", "HEAD" # As if this much was pushed already.
      commit "ana@work.example", "config/app.yml" => "token: ghp_#{'aB3' * 12}\n", ".env" => "PORT=3000\n"
      commit "ana@work.example", "config/app.yml" => "token: <%= ENV['TOKEN'] %>\n", ".env.example" => "PORT=3000\n"
      commit "ana@work.example", "loan.rb" => "binding.irb\nclass Loan; end\n",
                                 "notes.md" => "Use `binding.irb` to look around.\n",
                                 "config/database.yml" => "url: postgres://postgres:postgres@localhost:5432/app\n"
    end

    private

    def commit(email, files)
      files.each do |name, text|
        path = File.join(@folder, name)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, text)
      end
      git "add", "-A"
      git "-c", "user.name=Ana", "-c", "user.email=#{email}", "commit", "-q", "-m", "Change"
    end

    def git(*)
      output, status = Open3.capture2e(PLAIN_ENVIRONMENT, "git", *, chdir: @folder, unsetenv_others: true)
      raise output unless status.success?
    end
  end
end
