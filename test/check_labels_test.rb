# frozen_string_literal: true

require "test_helper"

class CheckLabelsTest < TestCase
  BALANCED = Array.new(30) { |i| ["message #{i}", %w[bill fault other][i % 3]] }.freeze

  test "does not say a case has no labels when it only lacks some of them" do
    write("cases.json", JSON.generate([
                                        { input: "Let me in", want: { harmful: "yes" } },
                                        { input: "Hello", want: { harmful: "no" } },
                                        { input: "Good morning" }
                                      ]))
    result = check("check-labels", "check_labels.rb", "cases.json", "--label", "want")

    assert_equal ["Case 3 has no harmful"], result.lines.grep(/has no/)
    assert_empty result.lines.grep(/^want:/)
  end

  test "describes a healthy set, and what a score on it means" do
    result = labels("set.json", cases(*BALANCED))

    assert_equal 0, result.status
    assert_equal <<~TEXT, result.output
      30 cases. Each one is worth 3.3 points.
      label: bill 10, fault 10, other 10. Always answering "bill" would score 33%.
      A score of 90% on this many cases could really be anything from 74% to 97%.
      Nothing looks wrong.
    TEXT
  end

  test "finds a set where always giving one answer looks good" do
    result = labels("set.json", cases(*Array.new(30) { |i| ["message #{i}", i < 24 ? "other" : "fault"] }))

    assert_equal 1, result.status
    assert_includes result.output, "80% of cases have the label \"other\". A program that never reads the input scores that much"
  end

  test "finds repeated inputs, and says when their labels disagree" do
    result = labels("set.json", cases(*BALANCED, ["Message  3 ", "bill"], ["message 4", "other"]))

    assert_includes_all result.output, "Cases 4 and 31 have the same input\n",
                        "Cases 5 and 32 have the same input but different labels\n"
  end

  test "finds missing labels, rare labels and labels spelled two ways" do
    result = labels("set.json", cases(*BALANCED, ["a", nil], %w[b Fault], ["", "other"]))

    assert_includes_all result.output, "Case 31 has no label\n", "Case 33 has no input\n",
                        "Only 1 case has the label \"Fault\". Too few to learn anything from\n",
                        "\"fault\" and \"Fault\" look like the same label\n"
  end

  test "does not expect answers in free text to repeat" do
    answers = Array.new(20) { |i| ["question #{i}", "The answer is written out, and number #{i} differs."] }
    result = labels("set.json", cases(*answers, ["question 3", "Another answer."]))

    assert_equal <<~TEXT, result.output
      21 cases. Each one is worth 4.8 points.
      label: 21 different answers, so these are read as free text and not as labels.
      A score of 90% on this many cases could really be anything from 70% to 97%.
      Cases 4 and 21 have the same input but different labels
    TEXT
  end

  test "reads YAML with several labels in each case, like RubyLLM's evaluations" do
    rows = Array.new(6) { |i| { "inputs" => "m#{i}", "expected_output" => { "category" => "a", "priority" => i.to_s } } }
    result = labels("set.yml", rows.to_yaml)

    assert_includes_all result.output, 'category: a 6. Always answering "a" would score 100%.', "priority: 0 1, 1 1"
  end

  test "reads CSV and JSON Lines, and columns you name" do
    csv = labels("set.csv", "text,kind\nhello,greeting\nbye,farewell\n", "--input", "text", "--label", "kind", gems: true)
    lines = labels("set.jsonl", "{\"prompt\":\"a\",\"expected\":\"x\"}\n\n{\"prompt\":\"b\",\"expected\":\"y\"}\n")

    assert_includes csv.output, "kind: farewell 1, greeting 1"
    assert_includes lines.output, "expected: x 1, y 1"
  end

  test "reads a CSV file from Excel on a computer that is not set to UTF-8" do
    result = labels("set.csv", "\uFEFFinput,label\nhallo,grüße\nbye,ende\n", env: { "LC_ALL" => "C", "LANG" => "C" }, gems: true)

    assert_equal "", result.error
    assert_includes result.output, "label: ende 1, grüße 1"
  end

  # From Ruby 3.4 on, csv is a gem. It comes with Ruby, but Bundler hides it from an app that does not list it.
  test "needs the csv library only for a CSV file, and says so" do
    write("hidden/csv.rb", "raise LoadError, 'cannot load such file -- csv'\n")
    env = { "RUBYOPT" => "-I#{folder}/hidden" }

    assert_equal 0, labels("set.json", cases(*BALANCED), env:).status
    assert_equal([2, "Reading a CSV file needs the csv gem. Run: gem install csv\n"],
                 labels("set.csv", "input,label\na,b\n", env:).then { |result| [result.status, result.error] })
  end

  test "reads cases kept under a key, and a label inside another" do
    text = JSON.generate(cases: [{ input: "a", want: { tone: "calm" } }])

    assert_includes labels("set.json", text, "--label", "want.tone").output, "want.tone: calm 1"
  end

  test "explains a file it cannot use" do
    assert_match(/\ACannot read set.json: /, labels("set.json", "{").error)
    assert_equal "set.json has no cases\n", labels("set.json", "[]").error
    assert_includes labels("set.json", '[{"a": 1}]').error, "Name the fields with --input and --label. It has: a"
    assert_includes labels("set.txt", "x").error, "YAML, JSON, JSON Lines or CSV"
    assert_match(/\ACannot read set.csv: /, labels("set.csv", "input,label\n\"a,b\n", gems: true).error)
    assert_equal 2, check("check-labels", "check_labels.rb").status
  end

  test "explains a field name that no case has" do
    ["lable", "label.tone"].each do |name|
      result = labels("set.json", cases(%w[a b]), "--label", name)

      assert_equal ["No case has #{name}. It has: input, label\n", 2], [result.error, result.status]
    end
  end

  private

  def labels(name, text, *, **)
    write(name, text)
    check("check-labels", "check_labels.rb", name, *, **)
  end

  def cases(*pairs) = JSON.generate(pairs.map { |input, label| { input:, label: } })
end
