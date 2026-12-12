# frozen_string_literal: true

require "test_helper"

class PluginTest < TestCase
  SKILLS = Dir.glob("#{PLUGIN}/skills/*/SKILL.md").to_h { |path| [File.basename(File.dirname(path)), path] }

  SKILLS.each do |name, path|
    test "#{name} is named after its folder and says when to use it" do
      fields = front_matter(path)

      assert_equal name, fields["name"]
      assert_match(/Use |Check every claim/, fields["description"])
      assert_operator fields["description"].size, :<, 400
    end

    test "#{name} only tells Claude to run scripts and skills that exist" do
      text = File.read(path)
      scripts = text.scan(%r{\$\{CLAUDE_SKILL_DIR\}/(scripts/[\w.]+)}).flatten.uniq
      others = text.scan(/`(check-[a-z]+)`/).flatten.uniq

      assert_empty(scripts.reject { |script| File.file?(File.join(File.dirname(path), script)) })
      assert_empty others - SKILLS.keys
    end
  end

  test "gives the doubter no tool that edits files" do
    tools = front_matter("#{PLUGIN}/agents/doubter.md")["tools"].split(", ")

    assert_equal %w[Bash Glob Grep Read], tools.sort
  end

  test "has a hook that works exactly as it is written in hooks.json" do
    git("init", "-q")
    git("-c", "user.name=Ana", "-c", "user.email=ana@example.com", "commit", "-q", "--allow-empty", "-m", "Start")
    command = [hook["command"], *hook["args"].map { |arg| arg.sub("${CLAUDE_PLUGIN_ROOT}", PLUGIN) }]
    input = { cwd: folder, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: "git push" } }
    output, status = Open3.capture2(PLAIN_ENVIRONMENT, *command, stdin_data: JSON.generate(input), unsetenv_others: true)

    assert_predicate status, :success?
    assert_equal "ask", JSON.parse(output).dig("hookSpecificOutput", "permissionDecision")
  end

  test "shows the hook every command, and gives up before Claude Code stops waiting for it" do
    within = hook["args"][hook["args"].index("--within") + 1]

    assert_equal "Bash", hooks["matcher"]
    refute_includes hook, "if"
    assert_operator within.to_i, :<=, hook["timeout"] - 10
  end

  test "is listed in the marketplace under the same name" do
    market = JSON.parse(File.read("#{ROOT}/.claude-plugin/marketplace.json"))["plugins"].first
    manifest = JSON.parse(File.read("#{PLUGIN}/.claude-plugin/plugin.json"))

    assert_equal manifest.values_at("name", "description"), market.values_at("name", "description")
    assert_equal PLUGIN, File.realpath(File.join(ROOT, market["source"]))
  end

  test "has eval cases that can fail, and cover every skill" do
    graders = Dir.glob("#{PLUGIN}/evals/*/prompt.md").map do |path|
      Dir.glob("#{File.dirname(path)}/graders/*.md").map { |file| front_matter(file) }
    end
    fired = graders.flatten.filter_map { |grader| grader["input_match"].to_s[/(check-\w+)/, 1] }

    assert_empty(graders.reject { |group| group.any? { |one| one["type"] != "tool_used" || one["max"]&.zero? } })
    assert_equal (SKILLS.keys - ["prove"]).sort, fired.uniq.sort
  end

  test "has nothing shaped like a key in its own files" do
    skip "Not a git repo" unless File.exist?("#{ROOT}/.git")
    result = check("check-push", "check_push.rb", "--history", in_folder: ROOT)

    assert_equal 0, result.status, result.output + result.error
  end

  private

  def front_matter(path) = YAML.safe_load(File.read(path)[/\A---\n(.*?)\n---\n/m, 1])
  def hooks = JSON.parse(File.read("#{PLUGIN}/hooks/hooks.json")).dig("hooks", "PreToolUse", 0)
  def hook = hooks["hooks"].first
end
