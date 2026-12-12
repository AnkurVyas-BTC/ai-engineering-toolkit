# frozen_string_literal: true

require "test_helper"

class CheckPushTest < TestCase
  # Put together here so that nothing shaped like a key is ever in this repo.
  GITHUB_KEY = "ghp_#{'aB3' * 12}".freeze
  KEY_TEXT = "MIIE#{'aB3x' * 15}".freeze
  HEADER = ["-----BEGIN RSA", "PRIVATE", "KEY-----"].join(" ").freeze
  DATABASE = ["postgres://app:", "s3cr3tpass", "@db.internal/app"].join.freeze

  def setup
    git("init", "-q", "-b", "main")
    sign_as("Ana", "ana@example.com")
    write("app.rb", "puts 1\n")
    commit("Start")
  end

  test "says who a first push will be published as" do
    result = push_check

    assert_equal "1 commit to push, by Ana <ana@example.com>.\nNothing looks wrong.\n", result.output
    assert_equal 0, result.status
  end

  test "has nothing to say when everything is pushed" do
    pushed

    assert_equal "Nothing to push.\n", push_check.output
  end

  test "finds a key, says where, and does not print it" do
    pushed
    write("config/app.yml", "name: app\ntoken: #{GITHUB_KEY}\n")
    commit("Add config")
    result = push_check

    assert_equal 1, result.status
    assert_match(%r{^\h{7} config/app.yml:2  looks like a GitHub token \(ghp_…\)$}, result.output)
    refute_includes result.output, GITHUB_KEY
  end

  test "finds a key that a later commit removed, because the push still publishes it" do
    add_key
    write("app.rb", "KEY = ENV['KEY']\n")
    commit("Fix")

    assert_includes push_check.output, "looks like a GitHub token"
  end

  {
    "an AWS key" => "AKIA#{'Q7' * 8}",
    "an OpenAI key" => "sk-proj-#{'aB3_' * 10}",
    "an Anthropic key" => "sk-ant-api03-#{'aB3-' * 10}",
    "a Slack token" => "xoxb-#{'12345-' * 4}aBcD",
    "a Stripe live key" => "sk_live_#{'aB3' * 8}",
    "a Google API key" => "AIza#{'aB3_x' * 7}",
    "a private key" => "#{HEADER}\n#{KEY_TEXT}",
    "a database password" => DATABASE
  }.each do |kind, value|
    test "recognises #{kind}" do
      write("notes.txt", "x = #{value}\n")
      commit("Add")

      assert_includes push_check.output, "looks like #{kind}"
    end
  end

  test "recognises a private key on one line, as it is kept in JSON" do
    write("key.json", JSON.generate(key: "#{HEADER}\n#{KEY_TEXT}\n"))
    commit("Add")

    assert_includes push_check.output, "key.json:1  looks like a private key"
  end

  test "leaves placeholders and lookalikes alone" do
    write("docs.md", <<~TEXT)
      AKIAIOSFODNN7EXAMPLE  sk-your-key-goes-here-please  sk-loading-spinner-container-large
      postgres://postgres:postgres@localhost:5432/app  postgres://app:${DB_PASSWORD}@db/app  #{"ghp_#{'x' * 36}"}
      postgres://user:password@host/app
      The file has to start with #{HEADER}
      and end with a line like it.
    TEXT
    commit("Docs")

    assert_equal 0, push_check.status
  end

  test "finds a key after a placeholder on the same line" do
    write("keys.txt", "ghp_#{'x' * 36} #{GITHUB_KEY}\n")
    commit("Add")

    assert_includes push_check.output, "keys.txt:1  looks like a GitHub token"
  end

  test "finds a key in a commit message" do
    git("commit", "-q", "--allow-empty", "-m", "Rotate the token\n\nIt was #{GITHUB_KEY}")

    assert_match(/^\h{7} commit message  looks like a GitHub token/, push_check.output)
  end

  test "finds a key and a private file that only a merge commit added" do
    git("switch", "-q", "-c", "side")
    write("side.rb", "puts 2\n")
    commit("Side")
    git("switch", "-q", "main")
    write("main.rb", "puts 3\n")
    commit("Main")
    git("merge", "-q", "--no-commit", "--no-ff", "side")
    write("app.rb", "KEY = '#{GITHUB_KEY}'\n")
    write(".env", "PORT=3000\n")
    commit("Merge")

    assert_match(/app.rb:1  looks like a GitHub token/, push_check.output)
    assert_match(/ \.env  is a private file/, push_check.output)
  end

  test "does not blame a merge for what was already published" do
    git("switch", "-q", "-c", "feature")
    write("feature.rb", "puts 2\n")
    commit("Feature")
    git("switch", "-q", "main")
    add_key
    pushed
    git("switch", "-q", "feature")
    git("merge", "-q", "--no-edit", "main")

    assert_equal "2 commits to push, by Ana <ana@example.com>.\nNothing looks wrong.\n", push_check.output
  end

  test "finds private files but not their examples" do
    ["config/master.key", ".env", "deploy/id_ed25519", ".env.example", "config/key.rb"].each do |path|
      write(path, "x\n")
    end
    commit("Add files")
    found = push_check.output.scan(/\h{7} (\S+)  is a private file/).flatten

    assert_equal %w[.env config/master.key deploy/id_ed25519], found.sort
  end

  test "does not complain again about a private file that was published before" do
    write(".env", "PORT=3000\n")
    commit("Add")
    pushed
    write(".env", "PORT=4000\n")
    commit("Change")

    assert_equal 0, push_check.status
  end

  test "finds a debugger or a merge marker that is still there, and not one that has gone" do
    write("app.rb", "binding.irb\nputs 1\n")
    commit("Debug")
    write("old.rb", "debugger\n")
    commit("Debug more")
    write("old.rb", "puts 2\n")
    write("merge.rb", "<<<<<<< HEAD\nputs 3\n")
    write("notes.md", "Use `binding.irb` to stop here.\n")
    commit("Tidy")
    result = push_check

    assert_equal 1, result.status
    assert_equal ["app.rb:1  still has binding.irb", "merge.rb:1  has a merge conflict marker"],
                 result.lines.grep(/  (?:still|has)/)
  end

  test "notices an author who has never committed to this repo" do
    pushed
    sign_as("Ana", "ana@work.example")
    write("app.rb", "puts 2\n")
    commit("Change")
    result = push_check

    assert_equal 1, result.status
    assert_includes result.output, "Ana <ana@work.example> has not committed to this repo before"
  end

  test "copes with odd file names and binary files" do
    write("naïve file.rb", "binding.pry\n")
    File.binwrite(File.join(folder, "logo.png"), "\x89PNG\x00\xff\xfe".b * 100)
    commit("Add")

    assert_includes push_check.output, "naïve file.rb:1  still has binding.pry"
  end

  test "checks another branch or remote when given the words git push would get" do
    git("branch", "feature")
    add_key
    pushed

    assert_equal "Nothing to push.\n", push_check("origin", "feature").output
    assert_includes push_check("public", "main").output, "looks like a GitHub token"
  end

  test "reads all of the history before a repo goes public, pushed or not" do
    add_key
    write("app.rb", "puts 1\n")
    commit("Remove key")
    pushed
    result = push_check("--history")

    assert_equal 1, result.status
    assert_includes_all result.output, "3 commits in all", "looks like a GitHub token"
  end

  test "has nothing to push in a repo with no commits" do
    Dir.mktmpdir do |empty|
      Open3.capture2e(PLAIN_ENVIRONMENT, "git", "init", "-q", chdir: empty)

      assert_equal "Nothing to push.\n", push_check(in_folder: empty).output
    end
  end

  test "cannot run outside a repo, or on a branch that does not exist" do
    Dir.mktmpdir { |empty| assert_equal 2, push_check(in_folder: empty).status }

    assert_equal([2, "There is no nope here.\n"], push_check("origin", "nope").then { |run| [run.status, run.error] })
  end

  test "runs on the old Ruby that comes with macOS" do
    skip "No system Ruby 2.6 here" unless `/usr/bin/ruby -v 2>&1`.start_with?("ruby 2.6")
    add_key
    result = push_check(ruby: "/usr/bin/ruby")

    assert_includes result.output, "looks like a GitHub token"
    assert_empty result.error
    assert_equal "deny", hook("(git push)", ruby: "/usr/bin/ruby")["permissionDecision"]
  end

  # ---- As a hook ----

  test "hook: stays out of the way for a clean push" do
    pushed
    write("app.rb", "puts 2\n")
    commit("Change")

    assert_nil hook("git push origin main")
    assert_nil hook("git push")
  end

  [
    "git status", "echo git push", "git stash push", "git push --dry-run", "git push -n", "git log --grep='git push'",
    "git commit -m 'git push later'", "git commit -m 'First; git push'", "git commit -m \"One\ngit push\ntwo\"",
    "git commit -m \"$(cat <<'EOF'\nFix it's bug\n\ngit push; (then) & done\nEOF\n)\"",
    "cat > notes.md <<EOF\ngit push\nEOF", "ls # git push", "grep -r 'git push' .", "git push origin --delete old",
    "git push origin :old", "git push origin clean", "git push origin clean:main", "git log --author=naïve"
  ].each do |command|
    test "hook: lets #{command.inspect} through, though the branch has a key" do
      git("branch", "clean")
      pushed
      add_key

      assert_nil hook(command)
    end
  end

  test "hook: copes with a computer that is not set to UTF-8" do
    assert_nil hook("git log --author=naïve", env: { "LC_ALL" => "C", "LANG" => "C" })
  end

  test "hook: stops a push that would publish a key" do
    pushed
    add_key
    answer = hook("git push")

    assert_equal %w[PreToolUse deny], answer.values_at("hookEventName", "permissionDecision")
    assert_includes_all answer["permissionDecisionReason"], "looks like a GitHub token", "stays in the history"
  end

  [
    "(git push)", "if true; then git push; fi", "timeout 60 git push", "env X=1 git push", "X=1 git push",
    "git status & git push", "echo $(git push)", "echo \"`git push`\"", "git \\\n  push", "git push 2>&1 | tail -5",
    "git push > push.log", "/usr/bin/git push", "{ git push; }", "! git push", "bash -c 'git push'", "eval 'git push'", "sudo -u me git push",
    "for i in 1 2; do git push && break; done", "git fetch && git push", "git branch --show-current; git push",
    "cat <<EOF\ntext\nEOF\ngit push", "git -C \"$PWD\" push", "git -c a.b=c push --force", "git push -u origin HEAD",
    "git push origin main:production", "git push origin +main", "git push --all", "git push --mirror",
    "git push origin 'refs/heads/*:refs/heads/*'", "git push -o ci.skip origin main"
  ].each do |command|
    test "hook: sees the push in #{command.inspect}" do
      pushed
      add_key

      assert_equal "deny", hook(command)&.fetch("permissionDecision")
    end
  end

  test "hook: checks the branch or tags being pushed, not the one that is checked out" do
    pushed
    git("switch", "-q", "-c", "feature")
    add_key
    git("tag", "v1")
    git("switch", "-q", "main")

    ["git push origin feature", "git push origin feature:main", "git push --all", "git push --tags",
     "git push origin tag v1"].each do |command|
      assert_equal "deny", hook(command)&.fetch("permissionDecision"), command
    end
    assert_nil hook("git push")
  end

  test "hook: knows that a mirror sends tags too" do
    git("switch", "-q", "--detach")
    add_key
    git("tag", "v1")
    git("switch", "-q", "main")
    pushed

    assert_nil hook("git push --all")
    assert_equal "deny", hook("git push --mirror")["permissionDecision"]
  end

  test "hook: follows git's own settings for where a plain push goes" do
    add_key
    pushed

    assert_nil hook("git push")
    ["branch.main.pushRemote", "remote.pushDefault", "branch.main.remote"].each do |setting|
      git("config", setting, "fork")

      assert_includes hook("git push").to_h["permissionDecisionReason"].to_s, "not on fork", setting
      git("config", "--unset", setting)
    end
  end

  test "hook: follows git's own settings for what a plain push sends" do
    pushed
    git("switch", "-q", "-c", "feature")
    add_key
    git("switch", "-q", "main")
    git("config", "push.default", "matching")

    assert_equal "deny", hook("git push")["permissionDecision"]
  end

  test "hook: asks about a key that another remote has and this one does not" do
    add_key
    pushed
    git("remote", "add", "public", "https://example.com/public.git")

    ["git push public main", "git push https://example.com/public.git main"].each do |command|
      answer = hook(command)

      assert_equal "ask", answer["permissionDecision"]
      assert_includes_all answer["permissionDecisionReason"], "looks like a GitHub token", "another remote"
    end
  end

  test "hook: knows a remote by its address" do
    git("remote", "add", "origin", "https://example.com/app.git")
    pushed

    assert_nil hook("git push https://example.com/app.git main")
  end

  test "hook: asks before a first push, and says whose name is on it" do
    answer = hook("git push -u origin main")

    assert_equal "ask", answer["permissionDecision"]
    assert_includes_all answer["permissionDecisionReason"], "first push", "origin", "Ana <ana@example.com>"
  end

  test "hook: asks about a debugger" do
    pushed
    write("app.rb", "binding.irb\n")
    commit("Debug")

    assert_equal "ask", hook("git push")["permissionDecision"]
  end

  test "hook: sees a new repo being made and pushed with gh" do
    add_key

    assert_equal "deny", hook("gh repo create app --public --source=. --push")["permissionDecision"]
    assert_nil hook("gh repo create app --public")
    assert_nil hook("gh pr list")
  end

  test "hook: finds the repo the push is for" do
    add_key

    Dir.mktmpdir do |elsewhere|
      ["git -C #{folder} push", "cd #{folder} && git push", "cd '#{folder}'; FOO=1 git push",
       "cd #{File.dirname(folder)} && cd #{File.basename(folder)} && git push"].each do |command|
        assert_equal "deny", hook(command, cwd: elsewhere)&.fetch("permissionDecision"), command
      end
      assert_nil hook("git push", cwd: elsewhere)
      assert_nil hook("(cd #{folder}); git push", cwd: elsewhere)
    end
  end

  ["cd \"$(git rev-parse --show-toplevel)\" && git push", "git push origin \"$BRANCH\"", "git -C \"$REPO\" push",
   "git --git-dir=/tmp/x push", "git push origin nope", "git push 'unfinished"].each do |command|
    test "hook: asks when it cannot tell what #{command.inspect} pushes" do
      pushed

      assert_equal "ask", hook(command)&.fetch("permissionDecision")
    end
  end

  ["git add -A && git commit -m 'Change' && git push", "git switch feature && git push", "git tag v2 && git push --tags",
   "git merge feature; git push"].each do |command|
    test "hook: wants #{command.inspect} in two steps, because the push does not exist yet" do
      pushed
      answer = hook(command)

      assert_equal "deny", answer["permissionDecision"]
      assert_includes answer["permissionDecisionReason"], "two separate commands"
    end
  end

  test "hook: stopping wins when one command has a bad push and a doubtful one" do
    add_key
    Dir.mktmpdir do |other|
      Open3.capture2e(PLAIN_ENVIRONMENT, "git", "clone", "-q", folder, "#{other}/copy")

      assert_equal "deny", hook("git push -u new main && git -C #{folder} push", cwd: "#{other}/copy")["permissionDecision"]
    end
  end

  test "hook: asks when a push is too large to check in time" do
    pushed
    add_key
    answer = hook("git push", within: "0.001")

    assert_equal "ask", answer["permissionDecision"]
    assert_includes answer["permissionDecisionReason"], "too large"
  end

  test "hook: asks instead of staying silent when it cannot read its input" do
    result = push_check("--hook", stdin: "not json")

    assert_equal "ask", JSON.parse(result.output).dig("hookSpecificOutput", "permissionDecision")
  end

  private

  def sign_as(name, email)
    git("config", "user.name", name)
    git("config", "user.email", email)
  end

  def commit(message)
    git("add", "-A")
    git("commit", "-q", "-m", message)
  end

  def add_key
    write("app.rb", "KEY = '#{GITHUB_KEY}'\n")
    commit("Add key")
  end

  # Makes everything so far look as if it was pushed already.
  def pushed = git("update-ref", "refs/remotes/origin/main", "HEAD")

  def push_check(*, **) = check("check-push", "check_push.rb", *, **)

  def hook(command, cwd: folder, within: nil, **)
    options = within ? ["--hook", "--within", within] : ["--hook"]
    result = push_check(*options, stdin: JSON.generate(cwd:, tool_input: { command: }), in_folder: cwd, **)

    assert_equal [0, ""], [result.status, result.error]
    JSON.parse(result.output).fetch("hookSpecificOutput") unless result.output.empty?
  end
end
