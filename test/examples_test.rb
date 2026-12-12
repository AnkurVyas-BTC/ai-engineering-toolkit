# frozen_string_literal: true

require "test_helper"
require_relative "../lib/examples"

class ExamplesTest < TestCase
  EXAMPLES = YAML.load_file(File.join(ROOT, "examples/planted.yml"))

  EXAMPLES.each do |example|
    skill = example["skill"]

    test "#{skill} finds every planted problem, raises no false alarm, and the README has the same numbers" do
      result = Examples.run(example)

      assert_equal result.planted, result.found
      assert_empty result.false_alarms
      example["fine"].reject { |text| result.planted.join.include?(text) }.each do |text|
        refute_includes result.output, text
      end
      assert_match(/`#{skill}`.*\| #{result.found.size} of #{result.planted.size} \| 0 \|/, File.read("#{ROOT}/README.md"))
    end
  end

  test "has an example for every skill that has a script" do
    with_scripts = Dir.glob("#{PLUGIN}/skills/*/scripts").map { |path| File.basename(File.dirname(path)) }

    assert_equal with_scripts.sort, EXAMPLES.map { |example| example["skill"] }.sort
  end

  test "the demo runs on a computer that is not set to UTF-8" do
    output, status = Open3.capture2e(PLAIN_ENVIRONMENT.merge("LC_ALL" => "C", "LANG" => "C"), RbConfig.ruby, "#{ROOT}/bin/demo",
                                     unsetenv_others: true)

    assert_predicate status, :success?, output
    assert_match(/^In total: (\d+) of \1 found, 0 false alarms\.$/, output)
  end
end
