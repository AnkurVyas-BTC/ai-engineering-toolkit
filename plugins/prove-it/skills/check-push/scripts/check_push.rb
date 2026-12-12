#!/usr/bin/env ruby
# frozen_string_literal: true

# Checks the commits that a git push would publish.
#
#   ruby check_push.rb                   Check what a plain git push would publish
#   ruby check_push.rb origin my-branch  Check another push. Give it the words git push would get
#   ruby check_push.rb --history         Check every commit there is, before a repo goes public
#   ruby check_push.rb --hook            Answer a Claude Code PreToolUse hook on stdin. With
#                                        --within 20, give up after 20 seconds and ask
#
# It reads every commit and commit message, not only the latest files. A key
# that was added and then removed is still published with the history.
#
# It finds keys by their shape, so it only knows the kinds listed below. It
# never prints one in full. It does not read files that git treats as binary.
#
# This file sticks to Ruby 2.6, the version that comes with macOS. A check on
# every push should not stop working because of an old Ruby.
#
# Exit status: 0 clean, 1 problems found, 2 could not run. A hook always exits
# 0 and puts its decision in JSON.

require "json"
require "open3"
require "strscan"
require "timeout"

class Repo
  class Failed < StandardError; end

  def initialize(folder)
    @folder = folder
  end

  def git(*args)
    output, error, status = Open3.capture3("git", "-c", "core.quotePath=false", "-c", "log.showSignature=false",
                                           *args, chdir: @folder)
    raise Failed, error.lines.first.to_s.chomp unless status.success?

    output.force_encoding("UTF-8").scrub
  end

  def lines(*args)
    git(*args).lines.map(&:chomp)
  end

  # For questions where "no" is an ordinary answer.
  def ask(*args)
    lines(*args)
  rescue Failed
    []
  end

  def exist?
    ask("rev-parse", "--is-inside-work-tree") == ["true"]
  end

  def empty?
    ask("rev-list", "--all", "--max-count=1").empty?
  end

  # Turns what a push names, such as main, HEAD, --tags or refs/heads/*, into
  # commits. Nil if one of them does not exist.
  def tips(names)
    found = names.map do |name|
      case name
      when "--branches" then refs("refs/heads")
      when "--tags" then refs("refs/tags")
      when /\*/ then refs(name)
      else ask("rev-parse", "--verify", "--quiet", "--end-of-options", "#{name}^{commit}")
      end
    end
    found.flatten unless names.zip(found).any? { |name, commits| commits.empty? && !name.match?(/\A--|\*/) }
  end

  def refs(pattern)
    lines("for-each-ref", "--format=%(objectname)", pattern)
  end

  # The remote a push goes to, by name if this repo has a name for it.
  def remote(given)
    return named(given) if given

    branch = ask("symbolic-ref", "--short", "--quiet", "HEAD").first
    setting("branch.#{branch}.pushremote") || setting("remote.pushdefault") || setting("branch.#{branch}.remote") ||
      "origin"
  end

  # What a push sends when it names no branch.
  def usual_names(remote)
    chosen = settings["remote.#{remote}.push"]
    return chosen.map { |spec| PushWords.source(spec) } if chosen
    return ["--branches"] if setting("push.default") == "matching"

    ["HEAD"]
  end

  private

  def named(remote)
    match = settings.find { |name, values| name.match?(/\Aremote\..*\.(?:push)?url\z/) && values.include?(remote) }
    match ? match.first[/\Aremote\.(.*)\.\w+\z/, 1] : remote
  end

  def setting(name)
    settings.fetch(name, []).last
  end

  def settings
    @settings ||= ask("config", "--list").each_with_object({}) do |line, all|
      name, value = line.split("=", 2)
      (all[name] ||= []) << value.to_s
    end
  end
end

# Reads the added lines out of "git log --patch". Each hunk says how many lines
# it holds, so a line of text that looks like a header cannot confuse this.
#
# A merge is compared with all its parents at once, and has one column of + and
# - for each. Only a line that is new to every parent came from the merge.
class PatchReader
  Added = Struct.new(:commit, :file, :number, :text)

  HUNK = /\A(@@+)((?: -\d+(?:,\d+)?)+) \+(\d+)(?:,(\d+))? @@/.freeze

  def initialize(patches)
    @patches = patches
    @commit = @file = @number = nil
    @old = []
    @new = 0
  end

  def added
    @lines = []
    @patches.each_line { |line| in_hunk? ? read_change(line.chomp) : read_header(line.chomp) }
    @lines
  end

  private

  def in_hunk?
    @new.positive? || @old.any?(&:positive?)
  end

  def read_change(line)
    return if line.start_with?("\\") # No newline at end of file.

    signs = line[0, @old.size].ljust(@old.size)
    removed = signs.include?("-")
    in_parent = removed ? "-" : " "
    @old = @old.each_with_index.map { |count, parent| signs[parent] == in_parent ? count - 1 : count }
    return if removed

    @lines << Added.new(@commit, @file, @number, line[@old.size..].to_s) if signs.delete("+").empty?
    @number += 1
    @new -= 1
  end

  def read_header(line)
    if line.start_with?("\u0001") then @commit = line.delete("\u0001")
    elsif line.start_with?("+++ b/") then @file = line.sub("+++ b/", "").chomp("\t")
    elsif (hunk = line.match(HUNK))
      @old = hunk[2].scan(/-\d+(?:,(\d+))?/).map { |size,| (size || 1).to_i }
      @number = hunk[3].to_i
      @new = (hunk[4] || 1).to_i
    end
  end
end

# Some commits, and what is wrong with them.
class Commits
  KEYS = {
    "an Anthropic key" => /\bsk-ant-[A-Za-z0-9_-]{20,}/,
    "an OpenAI key" => /\bsk-(?!ant-)(?=[\w-]*[A-Z])(?=[\w-]*[0-9])[A-Za-z0-9_-]{20,}/,
    "an AWS key" => /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/,
    "a GitHub token" => /\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})/,
    "a Slack token" => /\bxox[abprs]-[A-Za-z0-9-]{10,}/,
    "a Stripe live key" => /\b[sr]k_live_[A-Za-z0-9]{16,}/,
    "a Google API key" => /\bAIza[0-9A-Za-z_-]{35}/,
    "a database password" => %r{\b(?:postgres(?:ql)?|mysql2?|redis|mongodb(?:\+srv)?|amqps?)://
                                [^\s:/@]*:[^\s@/$<\#\{]{6,}@(?!localhost|127\.0\.0\.1)}x
  }.freeze
  PLACEHOLDER = /example|your|x{8}|\.\.\.|:(?:password|changeme|secret)@/i.freeze

  # The first line alone is not a key. Programs that read keys mention it.
  PRIVATE_KEY = %r{-----BEGIN\ (?:[A-Z]+\ )*PRIVATE\ KEY-----
                   (?:\\[nr]|[\s"'+,\\])*(?:[A-Za-z0-9+/=]{40,}|Proc-Type:)}x.freeze

  PRIVATE_FILES = %r{(?:\A|/)(?:
    \.env(?:\.(?:production|staging))?(?:\.local)? | \.env\.\w+\.local |
    master\.key | credentials/\w+\.key |
    id_(?:rsa|dsa|ecdsa|ed25519) | [^/]+\.(?:p12|pfx) | \.netrc | \.pgpass
  )\z}x.freeze

  CODE_FILES = /\.(?:rb|rake|erb|js|jsx|ts|tsx|mjs|py)\z/.freeze
  DEBUGGER = /\A\s*(binding\.(?:irb|pry|break|b)|byebug|debugger|breakpoint\(\))\s*;?\s*(?:(?:if|unless)\s.*)?\z/.freeze
  MERGE_MARKER = /\A<{7} \S/.freeze

  # Every commit that leads up to the tips, except those that lead up to known.
  def initialize(repo, tips, known)
    @repo = repo
    @tips = tips
    @range = [*tips, "--not", *known]
  end

  def list
    @list ||= @tips.empty? ? [] : @repo.lines("log", "--format=%h", *@range)
  end

  def authors
    @authors ||= @repo.lines("log", "--format=%an <%ae>", *@range).uniq
  end

  # These must not be published at all.
  def secrets
    @secrets ||= list.empty? ? [] : (keys(added) + keys(messages) + private_files).uniq
  end

  # Lines added by these commits that are still in the latest version.
  def leftovers
    added.group_by(&:file).sort_by(&:first).flat_map do |file, lines|
      suspects = lines.map(&:text).select { |text| leftover(file, text) }
      suspects.empty? ? [] : still_there(file, suspects)
    end.uniq
  end

  private

  def keys(lines)
    lines.each_with_index.flat_map do |line, index|
      after = lines[index + 1]
      joined = "#{line.text}\n#{after.text if after && [after.commit, after.file] == [line.commit, line.file]}"
      place = [line.file, line.number].compact.join(":")
      kinds_in(line.text, joined).map { |kind, start| "#{line.commit} #{place}  looks like #{kind} (#{start}…)" }
    end
  end

  def kinds_in(text, joined)
    found = KEYS.map do |kind, shape|
      key = text.scan(shape).find { |match| !match.match?(PLACEHOLDER) }
      [kind, key[0, 4]] if key
    end
    found << ["a private key", "----"] if text.include?("-----BEGIN") && joined.match?(PRIVATE_KEY)
    found.compact
  end

  def private_files
    each_commit("log", "--diff-filter=A", "--no-renames", "-c", "--name-only", "--format=%x01%h", *@range)
      .select { |_, file| file.match?(PRIVATE_FILES) }
      .map { |commit, file| "#{commit} #{file}  is a private file" }
  end

  def messages
    @messages ||= each_commit("log", "--format=%x01%h%n%B", *@range).map do |commit, text|
      PatchReader::Added.new(commit, "commit message", nil, text)
    end
  end

  # Pairs of a commit and a line that belongs to it.
  def each_commit(*args)
    commit = nil
    @repo.lines(*args).map do |line|
      commit = line.delete("\u0001") if line.start_with?("\u0001")
      [commit, line] unless line.empty? || line.start_with?("\u0001")
    end.compact
  end

  def still_there(file, suspects)
    @tips.flat_map do |tip|
      @repo.ask("show", "#{tip}:#{file}").each_with_index.map do |text, index|
        "#{file}:#{index + 1}  #{leftover(file, text)}" if suspects.include?(text)
      end.compact
    end
  end

  def leftover(file, text)
    return "has a merge conflict marker" if text.match?(MERGE_MARKER)

    "still has #{text[DEBUGGER, 1]}" if file.match?(CODE_FILES) && text.match?(DEBUGGER)
  end

  def added
    @added ||= PatchReader.new(
      @repo.git("log", "--patch", "--cc", "--unified=0", "--no-color", "--no-ext-diff", "--no-textconv",
                "--no-renames", "--src-prefix=a/", "--dst-prefix=b/", "--format=%x01%h", *@range)
    ).added
  end
end

# The words after "git push", read the way git reads them.
class PushWords
  TAKES_A_VALUE = %w[-o --push-option --receive-pack --exec].freeze

  attr_reader :remote, :names

  # The part of "main:production" that says what to send. Empty for a delete.
  def self.source(spec)
    return "--branches" if spec.delete("+") == ":"

    spec.sub(/\A\+/, "").split(":", 2).first.to_s
  end

  def initialize(words)
    @names = []
    @plain = []
    @remote = nil
    @tags = @dry_run = @delete = @only_deletes = false
    words = words.dup
    read_option(words.shift, words) until words.empty?
    @remote ||= @plain.shift
    read_names
  end

  # True if the push would send nothing: a dry run, or only deleting.
  def harmless?
    @dry_run || @delete || (@only_deletes && names.empty?)
  end

  private

  def read_option(word, rest)
    case word
    when "--dry-run", "-n" then @dry_run = true
    when "--delete", "-d" then @delete = true
    when "--all", "--branches" then names << "--branches"
    when "--mirror" then names.push("--branches", "--tags")
    when "--tags" then @tags = true
    when "--repo" then @remote = rest.shift
    when /\A--repo=(.*)/ then @remote = Regexp.last_match(1)
    when *TAKES_A_VALUE then rest.shift
    when /\A-/ then nil
    else @plain << word
    end
  end

  def read_names
    specs = []
    specs << (@plain.first == "tag" ? "refs/tags/#{@plain.shift(2).last}" : @plain.shift) until @plain.empty?
    sources = specs.map { |spec| self.class.source(spec) }.reject(&:empty?)
    @only_deletes = specs.any? && sources.empty?
    names.concat(sources)
    names << :usual if names.empty? && !@only_deletes
    names << "--tags" if @tags
  end
end

# What one push would publish.
class PushCheck
  class Unclear < StandardError; end

  attr_reader :remote

  def initialize(repo, words)
    @repo = repo
    @remote = repo.remote(words.remote)
    names = words.names.flat_map { |name| name == :usual ? repo.usual_names(@remote) : [name] }
    tips = repo.empty? ? [] : repo.tips(names)
    raise Unclear, "There is no #{names.join(' or ')} here." unless tips

    @new = Commits.new(repo, tips, ["--remotes"])
    @all = Commits.new(repo, tips, ["--remotes=#{remote}"])
  end

  def commits
    @all.list
  end

  def authors
    @all.authors
  end

  def first_push?
    @repo.refs("refs/remotes/#{remote}").empty?
  end

  # No remote has these yet, so there is still time.
  def secrets
    @new.secrets
  end

  # Some other remote has these. Only a person knows if it is a private one.
  def secrets_elsewhere
    @new.list.size == commits.size ? [] : @all.secrets - secrets
  end

  # These are probably mistakes, but only a person can tell.
  def doubts
    new_authors + @all.leftovers
  end

  private

  def new_authors
    return [] if @repo.refs("refs/remotes").empty?

    unknown = authors.select do |author|
      @repo.git("log", "--remotes", "-1", "--fixed-strings", "--author=#{author[/<.*>/]}").empty?
    end
    unknown.map { |author| "#{author} has not committed to this repo before" }
  end
end

# Splits a shell command into the simple commands inside it. It follows quotes,
# subshells, $(...) and heredocs, so that a commit message which mentions a push
# is not taken for one, and a push inside brackets is.
class ShellReader
  Word = Struct.new(:text, :unknown)

  class Unreadable < StandardError; end

  REDIRECT = /&>>?|<<<|>>|>\||[<>]&|<>|[<>](?!\()/.freeze
  HEREDOC = /<<(?!<)-?[ \t]*(?:'([^'\n]+)'|"([^"\n]+)"|\\?([^\s;&|()<>'"]+))/.freeze
  CARRIES_ON = /\\\r?\n/.freeze
  VARIABLE = /\$(?:\{[^}]*\}|\w+|[@*#?!$-])/.freeze
  KNOWN_VARIABLES = %w[$PWD $HOME].freeze

  # Each command is a list of words. A subshell sits between :open and :close.
  def self.read(text)
    new(text).read
  end

  def initialize(text)
    @in = StringScanner.new(text)
    @found = []
    @heredocs = []
    @words = []
    @word = @skip_word = nil
  end

  def read
    read_commands(nil)
    @found
  end

  private

  def read_commands(closing)
    outer = [@words, @word, @skip_word]
    @words = []
    @word = @skip_word = nil
    until closing ? @in.skip(closing) : @in.eos?
      raise Unreadable if @in.eos?

      read_next
    end
    end_command
    @words, @word, @skip_word = outer
  end

  def read_next
    start = @in.pos
    read_space
    read_operator if @in.pos == start
    read_word if @in.pos == start
  end

  def read_space
    if @in.skip(/[ \t]+/) then end_word
    elsif @in.skip(/\r?\n/)
      end_command
      skip_heredocs
    elsif @word.nil? then @in.skip(/#[^\n]*/)
    end
  end

  def read_operator
    @in.skip(/\d+(?=[<>])/) unless @word # The 2 in 2>&1.
    if @in.scan(HEREDOC)
      end_word
      @heredocs << (@in[1] || @in[2] || @in[3])
    elsif @in.skip(REDIRECT)
      end_word
      @skip_word = true
    elsif @in.skip(/[<>]?\(/)
      end_command
      subshell(/\)/)
    elsif @in.skip(/[;&|)]+/) then end_command
    end
  end

  def read_word
    if @in.skip(/\$?'/) then add(read_until(/'/).chomp("'"))
    elsif @in.skip(/"/) then read_quoted
    elsif @in.check(/[$`]/) then read_expansion
    elsif !@in.skip(CARRIES_ON) then add(@in.scan(/\\(.)/m) ? @in[1] : @in.getch)
    end
  end

  def read_quoted
    add("")
    until @in.skip(/"/)
      raise Unreadable if @in.eos?

      if @in.check(/[$`]/) then read_expansion
      elsif !@in.skip(CARRIES_ON) then add(@in.scan(/\\(["\\$`])/) ? @in[1] : @in.getch)
      end
    end
  end

  def read_expansion
    if @in.skip(/\$\(\(/) then add(read_until(/\)\)/), unknown: true)
    elsif @in.skip(/\$\(/) then substitute(/\)/)
    elsif @in.skip(/`/) then substitute(/`/)
    elsif @in.scan(VARIABLE)
      name = @in.matched.delete("{}")
      add(name, unknown: !KNOWN_VARIABLES.include?(name))
    else
      add(@in.getch)
    end
  end

  def read_until(ending)
    @in.scan_until(ending) || raise(Unreadable)
  end

  def substitute(closing)
    add("", unknown: true)
    subshell(closing)
  end

  def subshell(closing)
    @found << :open
    read_commands(closing)
    @found << :close
  end

  def skip_heredocs
    @in.scan_until(/^[ \t]*#{Regexp.escape(@heredocs.shift)}[ \t]*$/) || @in.terminate until @heredocs.empty?
  end

  def add(text, unknown: false)
    @word ||= Word.new(+"", false)
    @word.text << text
    @word.unknown ||= unknown
  end

  def end_word
    @words << @word if @word && !@skip_word
    @skip_word = nil if @word
    @word = nil
  end

  def end_command
    end_word
    @found << @words unless @words.empty?
    @words = []
  end
end

# Follows a shell command from folder to folder, and collects its pushes.
class PushFinder
  Push = Struct.new(:folder, :words, :unknown, :changed)

  KEYWORDS = %w[if then elif else while until do ! { time].freeze
  WRAPPERS = %w[env command exec builtin sudo doas nohup timeout nice stdbuf caffeinate xargs].freeze
  SHELLS = %w[sh bash zsh dash].freeze
  PROGRAMS = ["git", "gh", "cd", "pushd", "eval", *SHELLS].freeze

  # After one of these, what there is to push is not what there was.
  CHANGES = %w[commit switch checkout merge rebase cherry-pick pull reset am revert tag branch update-ref].freeze
  ONLY_LISTS = %w[-l --list --].freeze
  TAKES_A_VALUE = %w[-C -c --git-dir --work-tree].freeze

  attr_reader :pushes

  def initialize(command, folder)
    @folder = folder
    @pushes = []
    @changed = false
    follow(command)
  end

  private

  def follow(command)
    folders = []
    ShellReader.read(command).each do |words|
      case words
      when :open then folders << @folder
      when :close then @folder = folders.pop
      else run(words)
      end
    end
  end

  def run(words)
    words = program(words)
    name = words.empty? ? "" : File.basename(words.first.text)
    rest = words.drop(1)
    case name
    when "git" then git(rest)
    when "gh" then gh(rest)
    when "cd", "pushd" then @folder = place(rest.find { |word| !word.text.match?(/\A-./) } || ShellReader::Word.new("$HOME"))
    when "eval" then follow(rest.map(&:text).join(" "))
    when *SHELLS then follow_script(rest)
    end
  end

  # Drops what can come before a program, such as X=1, then, env or timeout 60.
  def program(words)
    words = words.drop_while { |word| KEYWORDS.include?(word.text) || word.text.match?(/\A\w+=/) }
    return words unless words.any? && WRAPPERS.include?(File.basename(words.first.text))

    words.drop_while { |word| !PROGRAMS.include?(File.basename(word.text)) }
  end

  def follow_script(words)
    option = words.index { |word| word.text.match?(/\A-\w*c\z/) }
    follow(words[option + 1].text) if option && words[option + 1]
  end

  # Git's own options come before its command, and some name another folder.
  def git(words)
    words = words.dup
    folder = @folder
    while words.any? && words.first.text.start_with?("-")
      option = words.shift.text
      value = words.shift if TAKES_A_VALUE.include?(option)
      folder = place(value, folder) if option == "-C" && value
      folder = nil if option.match?(/\A--(?:git-dir|work-tree)/)
    end
    git_command(words, folder) if words.any?
  end

  def git_command(words, folder)
    @changed ||= changes?(words)
    push(folder, words.drop(1)) if words.first.text == "push"
  end

  def changes?(words)
    command, *rest = words.map(&:text)
    return false unless CHANGES.include?(command)
    return true unless %w[tag branch checkout].include?(command)

    (rest & ONLY_LISTS).empty? && rest.any? { |word| !word.start_with?("-") }
  end

  # gh repo create --push sends the branch to a remote that does not exist yet.
  def gh(words)
    texts = words.map(&:text)
    return unless texts.first(2) == %w[repo create] && texts.include?("--push")

    at = texts.index("--remote")
    push(@folder, [ShellReader::Word.new(at ? texts[at + 1].to_s : "origin", false)])
  end

  def push(folder, words)
    pushes << Push.new(folder, PushWords.new(words.map(&:text)), folder.nil? || words.any?(&:unknown), @changed)
  end

  # Nil when only the shell could say which folder this is.
  def place(word, from = @folder)
    return if from.nil? || word.unknown || word.text == "-"

    File.expand_path(word.text.gsub("$PWD", from).gsub("$HOME", Dir.home), from)
  end
end

# Decides whether the command Claude is about to run may push.
class PushHook
  TWO_STEPS = "This command changes commits or branches and pushes in one go, so what it will push cannot be checked " \
              "first. Run the push as its own command. Use two separate commands."

  SECRET_ADVICE = "Tell the user. Do not push another way. Deleting it in a new commit is not enough, because it " \
                  "stays in the history. If this is a false alarm, the user can push from their own terminal."

  UNCLEAR = "check-push cannot tell what this command pushes. Look at what will be published before you go on."

  def self.decide(decision, reason)
    { "hookEventName" => "PreToolUse", "permissionDecision" => decision, "permissionDecisionReason" => reason }
  end

  def initialize(input)
    @command = input.fetch("tool_input").fetch("command")
    @folder = input["cwd"] || Dir.pwd
  end

  # Nil means no opinion, and Claude Code carries on as usual.
  def answer
    answers = PushFinder.new(@command, @folder).pushes.map { |push| judge(push) }.compact
    answers.find { |answer| answer["permissionDecision"] == "deny" } || answers.first
  rescue ShellReader::Unreadable
    decide("ask", UNCLEAR) if @command.match?(/\bpush\b/)
  end

  private

  def decide(decision, reason)
    self.class.decide(decision, Array(reason).join("\n"))
  end

  def judge(push)
    return if push.words.harmless?
    return decide("deny", TWO_STEPS) if push.changed
    return decide("ask", UNCLEAR) if push.unknown

    repo = Repo.new(push.folder)
    report(PushCheck.new(repo, push.words)) if File.directory?(push.folder) && repo.exist?
  rescue PushCheck::Unclear => e
    decide("ask", [e.message, UNCLEAR])
  end

  def report(check)
    return if check.commits.empty?
    return decide("deny", ["This push would publish:", *check.secrets, SECRET_ADVICE]) if check.secrets.any?

    doubts = check.doubts + elsewhere(check) + first_push(check)
    decide("ask", [*doubts, "Push anyway?"]) if doubts.any?
  end

  def elsewhere(check)
    found = check.secrets_elsewhere
    found.any? ? ["These are already on another remote, but not on #{check.remote}:", *found] : []
  end

  def first_push(check)
    return [] unless check.first_push?

    ["This is the first push from here to #{check.remote}.",
     "Its commits will be published as #{check.authors.join(', ')}."]
  end
end

def run_hook(seconds)
  Thread.report_on_exception = false # Stopping git halfway is not worth a stack trace.
  answer = Timeout.timeout(seconds) { PushHook.new(JSON.parse($stdin.read.force_encoding("UTF-8"))).answer }
  puts JSON.generate("hookSpecificOutput" => answer) if answer
rescue Timeout::Error
  reason = "This push is too large to check in #{seconds} seconds. Run check_push.rb yourself before you go on."
  puts JSON.generate("hookSpecificOutput" => PushHook.decide("ask", reason))
rescue StandardError => e
  puts JSON.generate("hookSpecificOutput" => PushHook.decide("ask", "#{PushHook::UNCLEAR} (#{e.class})"))
end

def count(commits)
  commits.size == 1 ? "1 commit" : "#{commits.size} commits"
end

def report(title, problems)
  puts title, problems.empty? ? "Nothing looks wrong." : problems
  problems.empty? ? 0 : 1
end

def check_history(repo)
  history = Commits.new(repo, repo.tips(["--branches", "--tags"]) + repo.refs("refs/remotes"), [])
  return report("No commits yet.", []) if history.list.empty?

  report("#{count(history.list)} in all, by #{history.authors.join(', ')}.", history.secrets)
end

def check_push(repo, words)
  check = PushCheck.new(repo, PushWords.new(words))
  if check.commits.empty?
    puts "Nothing to push."
    return 0
  end

  report("#{count(check.commits)} to push, by #{check.authors.join(', ')}.",
         check.secrets + check.secrets_elsewhere + check.doubts)
end

def run_check(words)
  repo = Repo.new(Dir.pwd)
  raise Repo::Failed, "This is not a git repo." unless repo.exist?

  words.delete("--history") ? check_history(repo) : check_push(repo, words)
rescue Repo::Failed, PushCheck::Unclear => e
  warn e.message
  2
end

if $PROGRAM_NAME == __FILE__
  if ARGV.delete("--hook")
    within = ARGV.index("--within")
    run_hook(within ? ARGV[within + 1].to_f : 20)
  else
    exit run_check(ARGV)
  end
end
