# frozen_string_literal: true

require "test_helper"

class CheckReadmeTest < TestCase
  ALL_FINE = "No broken files, links or commands in README.md.\n"

  def setup
    write("lib/app.rb")
    write("docs/guide.md", "# Guide\n\n## Set up\n")
    write("bin/start", "#!/bin/sh\n")
    File.chmod(0o755, File.join(folder, "bin/start"))
  end

  test "passes a README whose links, files and commands all exist" do
    result = readme(<<~MARKDOWN)
      # My App (beta)

      See [the guide](docs/guide.md), [setting up](docs/guide.md#set-up), [below](#run-it) or [the top](#my-app-beta).
      The code is in `lib/app.rb` and `lib/`. Elsewhere: [site](https://example.com), [mail](mailto:a@example.com).

      ## Run it

      ```
      bin/start --port 3000   # starts it
      ```
    MARKDOWN

    assert_equal [ALL_FINE, 0], [result.output, result.status]
  end

  test "finds links to files and headings that do not exist" do
    result = readme("[a](docs/gone.md)\n[b](docs/guide.md#nope)\n\n![logo](logo.png) [c](#missing)\n")

    assert_equal 1, result.status
    assert_equal ["README.md:1  docs/gone.md does not exist", "README.md:2  docs/guide.md has no heading #nope",
                  "README.md:4  logo.png does not exist", "README.md:4  README.md has no heading #missing"], result.lines
  end

  test "finds files named in text and commands, and scripts that cannot run" do
    write("bin/stop", "#!/bin/sh\n")
    result = readme("Edit `lib/gone.rb`.\n\n```sh\n$ bin/start\nbin/stop && bin/missing --now\nruby lib/nope.rb\n```\n")

    assert_equal ["README.md:1  lib/gone.rb does not exist", "README.md:5  bin/stop is not executable",
                  "README.md:5  bin/missing does not exist", "README.md:6  lib/nope.rb does not exist"], result.lines
  end

  test "does not complain about things that are not this repo's files" do
    result = readme(<<~MARKDOWN)
      Add `config/initializers/app.rb` to your own app. Use `lib/*.rb`, `lib/<name>.rb`, `and/or`, `GET /lib/x`, `1/2`.
      A [placeholder](<your-file>) and `lib/app.rb:12` and `[not a link](nowhere.md)`.

      ```ruby
      require "lib/not_checked"
      ```

      ```
      cd elsewhere && cat notes/todo.txt
      ```

          [indented code](gone.md)
    MARKDOWN

    assert_equal [ALL_FINE, 0], [result.output, result.status]
  end

  test "knows that a gem's README names files in the reader's app" do
    write("app.gemspec")
    write("config/locales/en.yml")
    result = readme("Edit `config/routes.rb`, then see `lib/gone.rb`.\n")

    assert_equal "README.md:1  lib/gone.rb does not exist\n", result.output
  end

  test "copes with links that are not valid addresses" do
    result = readme("[a](100%) [b](~nobody-here/x) [c](a%00b) `lib/~x` `./` `../`\n")

    assert_empty result.error
    assert_includes_all result.output, "README.md:1  100% is not a valid link\n", "README.md:1  a%00b is not a valid link\n"
  end

  test "copes with a file that is not UTF-8, and a computer that is not set to it" do
    File.binwrite(File.join(folder, "README.md"), "# Caf\xE9\n\n`lib/gone.rb`\n".b)
    old = check("check-readme", "check_readme.rb")
    other = readme("# Über uns\n\n[a](#über-uns) `lib/gone.rb`\n", env: { "LC_ALL" => "C", "LANG" => "C" })

    assert_equal ["README.md:3  lib/gone.rb does not exist\n", ""], [old.output, old.error]
    assert_equal ["README.md:3  lib/gone.rb does not exist\n", ""], [other.output, other.error]
  end

  test "ignores the full stop after a path" do
    assert_equal 0, readme("Look in lib/app.rb. Or run `ruby ./lib/app.rb.`\n").status
  end

  test "does not read an example file list as commands" do
    result = readme("```\nlib/my_gem.rb  -> MyGem\n```\n\n```\n$ ruby lib/gone.rb\n```\n")

    assert_equal "README.md:6  lib/gone.rb does not exist\n", result.output
  end

  test "does not take three backticks in a sentence for the start of a block" do
    assert_equal "README.md:3  docs/gone.md does not exist\n", readme("```x``` is code.\n\n[a](docs/gone.md)\n").output
  end

  test "accepts a file that git ignores when it is made later, but not as a link" do
    git("init", "-q")
    write(".gitignore", "lib/made.rb\nnotes.md\n")
    write("notes.md")
    result = readme("Run it, then open `lib/made.rb`.\n[made](lib/made.rb)\n[notes](notes.md)\n")

    assert_equal ["README.md:2  lib/made.rb does not exist", "README.md:3  notes.md is ignored by git, so it is only here"],
                 result.lines
  end

  test "names headings the way GitHub does" do
    result = readme(<<~MARKDOWN)
      # Use

      # Use

      ## 🚀 Getting started
      ## Notices ❗

      Underlined
      ==========

      So is this
      ---

      [one](#use) [two](#use-1) [emoji](#-getting-started) [after](#notices-) [a](#underlined) [b](#so-is-this)
      [top](#) [also the top](#top) [long form](#user-content-underlined)
      [three](#use-2) [emoji](#getting-started)
    MARKDOWN

    assert_equal ["README.md:16  README.md has no heading #use-2", "README.md:16  README.md has no heading #getting-started"],
                 result.lines
  end

  test "checks several files, each from its own folder" do
    write("docs/guide.md", "[back](../README.md) [bad](README.md)\n")
    write("README.md", "[guide](docs/guide.md)")
    result = check("check-readme", "check_readme.rb", "README.md", "docs/guide.md")

    assert_equal ["docs/guide.md:1  docs/README.md does not exist"], result.lines
  end

  test "accepts paths from the README's own folder or from the top of the repo" do
    git("init", "-q")
    write("parts/api/bin/serve", "#!/bin/sh\n")
    File.chmod(0o755, File.join(folder, "parts/api/bin/serve"))
    write("parts/api/README.md", "Run `bin/serve`. The code is in `lib/app.rb`. Not `bin/gone`.\n")

    assert_equal "parts/api/README.md:1  bin/gone does not exist\n",
                 check("check-readme", "check_readme.rb", "parts/api/README.md").output
  end

  test "stays quick when a file has thousands of links to its own headings" do
    write("README.md", Array.new(3000) { |i| "# Part #{i}\n\n[back](#part-#{i})\n" }.join("\n"))
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = check("check-readme", "check_readme.rb")

    assert_equal 0, result.status
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
  end

  test "lists the claims a person or agent still has to prove" do
    result = readme(<<~MARKDOWN, "--claims")
      # App 2

      It handles 5,000 requests a second. It is written in Ruby. It never loses a job!
      Needs Ruby 3.3 or newer.

      ```
      echo 12
      ```

      | Case | Time |
      | --- | --- |
      | Fast | 12 ms |
    MARKDOWN

    assert_equal 0, result.status
    assert_equal ["README.md:3  It handles 5,000 requests a second.", "README.md:3  It never loses a job!",
                  "README.md:4  Needs Ruby 3.3 or newer.", "README.md:12  | Fast | 12 ms |"], result.lines
  end

  test "does not take a number in an address, or anything in a hidden comment, for a claim" do
    result = readme(<<~MARKDOWN, "--claims")
      ![Ruby](https://img.example.com/badge-CC342D.svg?size=12) ![Rails](https://img.example.com/7.svg)

      See <https://example.com/v2> or <a href="https://example.com/3">this</a>. It [never fails](https://example.com/4).

      <!--
      It is 100% safe.
      [old](gone.md)
      -->
      <!-- Version 5 -->
      It starts in 2 seconds.
    MARKDOWN

    assert_equal ["README.md:3  It [never fails].", "README.md:10  It starts in 2 seconds."], result.lines
    assert_equal 0, check("check-readme", "check_readme.rb").status
  end

  test "does not take the number of a list item for a claim, and removes an address whole" do
    result = readme(<<~MARKDOWN, "--claims")
      1. Install it.
      2. It starts in 2 seconds.
      10) Run it
      - Read `https://docs.example.com/v<major>.0.0/` first. Or https://example.com/7. It never stops.
    MARKDOWN

    assert_equal ["README.md:2  It starts in 2 seconds.", "README.md:4  It never stops."], result.lines
  end

  test "lists a claim in a quote with a line under it" do
    assert_equal ["README.md:1  > It never fails."], readme("> It never fails.\n---\n", "--claims").lines
  end

  test "says so when there is nothing to check" do
    result = check("check-readme", "check_readme.rb", "NOPE.md")

    assert_equal ["NOPE.md does not exist\n", 2], [result.error, result.status]
  end

  private

  def readme(text, *, **)
    write("README.md", text)
    check("check-readme", "check_readme.rb", *, **)
  end
end
