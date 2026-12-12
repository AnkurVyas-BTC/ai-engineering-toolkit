#!/usr/bin/env ruby
# frozen_string_literal: true

# Finds links, files, headings and commands in Markdown that do not exist.
#
#   ruby check_readme.rb [FILE...]            Check files. README.md by default
#   ruby check_readme.rb --claims [FILE...]   List sentences that need proof
#
# It only reports a path when the first folder in it exists here. A README often
# names files in the reader's own app, and those are not mistakes. It checks
# links more strictly than other text.
#
# Exit status: 0 clean, 1 problems found, 2 could not run.

require "open3"
require "pathname"
require "uri"

# Splits Markdown into numbered lines, each marked as text, shell code, other
# code or a heading.
class MarkdownFile
  Line = Struct.new(:number, :text, :kind)

  SHELL = %w[sh bash zsh shell console].freeze
  COMMAND = %r{\A\s*(?:[$%]\s|(?:\./)?(?:bin|exe|script)/)}
  LIST_ITEM = /\A\s*(?:[-*+]|\d+[.)])\s/
  UNDERLINE = /\A {0,3}(?:=+|-+)\s*\z/
  FENCE = /\A\s*(`{3,}(?=[^`]*\z)|~{3,})/

  attr_reader :path, :lines

  def initialize(path)
    @path = path
    @fence = nil
    @comment = false
    @in_list = false
    @lines = File.readlines(path, chomp: true, encoding: "UTF-8").map(&:scrub).map.with_index(1) do |text, number|
      Line.new(number, text, kind_of(text))
    end
    @lines.each_cons(2) { |line, below| line.kind = :heading if underlined?(line, below) }
  end

  def text = lines.select { |line| line.kind == :text }

  # The names GitHub gives to headings, so links can point at them.
  def anchors = @anchors ||= find_anchors

  private

  def find_anchors
    seen = Hash.new(0)
    headings = lines.select { |line| line.kind == :heading }.map do |line|
      name = slug(line.text)
      seen[name] += 1
      seen[name] == 1 ? name : "#{name}-#{seen[name] - 1}"
    end
    headings + lines.flat_map { |line| line.text.scan(/<[^>]+\b(?:id|name)="([^"]+)"/).flatten }
  end

  def underlined?(line, below)
    line.kind == :text && below.kind == :text && below.text.match?(UNDERLINE) && !line.text.match?(/\A\s*(?:\z|[|>])/)
  end

  def kind_of(text)
    return comment_line(text) if @comment || (@fence.nil? && text.match?(/\A\s*<!--/))

    marker = text[FENCE, 1]
    return fence_line(marker, text) if marker && (@fence.nil? || text.strip.start_with?(@fence[:marker]))

    @fence ? fenced(text) : plain(text)
  end

  # Nobody sees these on the page.
  def comment_line(text)
    @comment = !text.include?("-->")
    :comment
  end

  def plain(text)
    @in_list = text.match?(LIST_ITEM) || (@in_list && (text.empty? || text.start_with?(" ")))
    return :code if text.match?(/\A {4}\S/) && !@in_list

    text.match?(/\A {0,3}\#{1,6}\s/) ? :heading : :text
  end

  def fence_line(marker, text)
    language = text.strip.delete_prefix(marker).split.first.to_s.downcase
    @fence = @fence ? nil : { marker:, language: }
    :code
  end

  # A block with no language may be commands, output or a list of files. Only
  # lines that look like commands count.
  def fenced(text)
    shell = SHELL.include?(@fence[:language]) || (@fence[:language].empty? && text.match?(COMMAND))
    shell ? :shell : :code
  end

  # GitHub drops an emoji but keeps the space next to it, which becomes a hyphen.
  def slug(heading)
    heading.sub(/\A\s*#+\s+/, "").sub(/\s+#+\s*\z/, "").gsub(/!?\[([^\]]*)\]\([^)]*\)/, '\1')
           .strip.downcase.gsub(/[^\p{L}\p{M}\p{N}\p{Pc}\- ]/u, "").tr(" ", "-")
  end
end

class ReadmeCheck
  PATH = %r{\A(?:\./)?[\w.-]+(?:/[\w.@-]+)*/?\z}

  # A gem's README is about the reader's app, which is where these live.
  READERS_FOLDERS = %w[app config db].freeze

  # These name files that do not exist yet, or branches that look like paths.
  MAKES_FILES = %w[git mkdir touch cp mv tee curl wget].freeze

  def initialize(path)
    @file = MarkdownFile.new(path)
    @others = {}
    @ignored = {}
    @folder = Pathname(path).dirname.expand_path
    @root = find_root
  end

  def problems
    @file.lines.flat_map do |line|
      found = case line.kind
              when :text, :heading then links(line.text) + code_spans(line.text)
              when :shell then command(line.text)
              else []
              end
      found.uniq.map { |problem| "#{@file.path}:#{line.number}  #{problem}" }
    end
  end

  private

  def find_root
    top, status = Open3.capture2("git", "rev-parse", "--show-toplevel", chdir: @folder.to_s, err: File::NULL)
    Pathname(status.success? ? top.chomp : Dir.pwd)
  rescue Errno::ENOENT
    Pathname(Dir.pwd)
  end

  def links(text)
    text = text.gsub(/(`+).+?\1/, "")
    shapes = [/\]\(\s*([^)\s]+)/, /\A {0,3}\[[^\]]+\]:\s+(\S+)/, /(?:src|href)="([^"]+)"/]
    shapes.flat_map { |shape| text.scan(shape).flatten }.filter_map { |target| broken_link(target) }
  end

  def broken_link(target)
    return if target.match?(%r{\A(?:[a-z][a-z0-9+.-]*:|//|[<\[])}i)

    name, anchor = target.split("#", 2)
    path = locate(URI.decode_uri_component(name.sub(/\?.*/, "")))
    return unless path.to_s.start_with?(@root.realpath.to_s, @root.to_s) # ../../issues points at GitHub itself.
    return "#{relative(path)} does not exist" unless path.exist?
    return "#{relative(path)} is ignored by git, so it is only here" if path != locate("") && ignored?(path)

    "#{relative(path)} has no heading ##{anchor}" if anchor && !heading?(path, anchor)
  rescue ArgumentError
    "#{target} is not a valid link"
  end

  def locate(name)
    return Pathname(@file.path).expand_path if name.empty?

    name.start_with?("/") ? @root.join(name.delete_prefix("/")) : @folder.join(name).cleanpath
  end

  # Browsers go to the top of the page for an empty name and for #top. GitHub
  # puts user-content- before each name and accepts links with it or without.
  def heading?(path, anchor)
    return true if ["", "top"].include?(anchor) || !path.extname.match?(/\A\.(?:md|markdown)\z/i)

    (@others[path] ||= MarkdownFile.new(path.to_s)).anchors.include?(anchor.downcase.delete_prefix("user-content-"))
  end

  def code_spans(text) = text.scan(/(`+)(.+?)\1/).flat_map { |_, code| command(code) }

  # Checks each part of a line such as: cd docs && bin/build lib/app.rb
  def command(text)
    places = [@folder, @root].uniq
    text.sub(/\A\s*[$%]\s+/, "").sub(/(?:\A|\s)#.*/, "").split(/&&|\|\||[|;]/).flat_map do |part|
      words = part.split.drop_while { |word| word.match?(/\A\w+=/) }
      inside = places.map { |place| place.join(words[1]) }.select(&:directory?) if words.first == "cd" && words[1]
      places = inside if inside&.any?
      MAKES_FILES.include?(words.first) ? [] : missing_files(words, places)
    end
  end

  def missing_files(words, places)
    words.each_with_index.filter_map do |word, index|
      word = word.sub(/[.,:;]+\z/, "").sub(/:\d+(?:-\d+)?\z/, "")
      next if after_redirect?(words, index) || !word.include?("/") || !word.match?(PATH)

      file_problem(word, places, first_word: index.zero?)
    end
  end

  def file_problem(word, places, first_word:)
    folder = word.delete_prefix("./").split("/").first
    paths = places.select { |place| ours?(folder, place) }.map { |place| place.join(word) }
    return if paths.empty?
    return "#{word} does not exist" if paths.all? { |path| missing?(path) }

    "#{word} is not executable" if first_word && paths.find(&:exist?).then { |path| path && blocked_script?(path) }
  end

  # Says whether a path that starts with this folder is about this repo.
  def ours?(folder, place)
    return false if folder.nil?

    place.join(folder).directory? && !(READERS_FOLDERS.include?(folder) && @root.glob("*.gemspec").any?)
  end

  def after_redirect?(words, index) = index.positive? && words[index - 1].end_with?(">")

  # A file named on its own in a sentence is not a command, so only files in
  # the usual places for commands have to be executable.
  def blocked_script?(path)
    path.file? && !path.executable? && %w[bin exe script].include?(path.dirname.basename.to_s)
  end

  # A file that git ignores may be made later, by a build for example.
  def missing?(path) = !path.exist? && !ignored?(path)

  def ignored?(path)
    @ignored.fetch(path) do
      _, status = Open3.capture2e("git", "check-ignore", "-q", path.to_s, chdir: @root.to_s)
      @ignored[path] = status.success?
    end
  rescue Errno::ENOENT
    false
  end

  def relative(path) = path.relative_path_from(Pathname(Dir.pwd)).to_s
end

# Sentences with a number or an absolute word. A script cannot tell whether
# they are true, so it lists them for someone who can.
class Claims
  ADDRESS = %r{(?<=\])\([^)]*\)|\b(?:src|href)="[^"]*"|https?://[^\s"`]*[^\s"`.,;:!?)]}
  ABSOLUTE = /\b(?:always|never|every|all|none|only|cannot|guarantee[sd]?|fastest|safest|zero)\b/i

  def initialize(path)
    @file = MarkdownFile.new(path)
  end

  def list
    paragraphs.flat_map { |lines| sentences(lines) }
              .select { |_, text| text.match?(/\d/) || text.match?(ABSOLUTE) }
              .map { |number, text| "#{@file.path}:#{number}  #{text}" }
  end

  private

  # Lines that belong together. A blank line, list item or table row starts a new group.
  def paragraphs
    @file.text.slice_when do |before, after|
      after.number != before.number + 1 || [before, after].any? { |line| line.text.strip.empty? || table?(line) } ||
        after.text.match?(MarkdownFile::LIST_ITEM)
    end
  end

  def table?(line) = line.text.strip.start_with?("|")

  def sentences(lines)
    number = lines.first.number
    text = lines.map { |line| line.text.sub(MarkdownFile::LIST_ITEM, "").gsub(ADDRESS, "") }.join("\n")
    text.split(/(?<=[.!?])(\s+)/).each_slice(2).map do |sentence, gap|
      found = [number, sentence.split.join(" ")]
      number += sentence.count("\n") + gap.to_s.count("\n")
      found
    end
  end
end

if $PROGRAM_NAME == __FILE__
  claims = ARGV.delete("--claims")
  files = ARGV.empty? ? ["README.md"] : ARGV
  missing = files.reject { |file| File.file?(file) }
  if missing.any?
    warn(missing.map { |file| "#{file} does not exist" })
    exit 2
  end

  if claims
    puts(files.flat_map { |file| Claims.new(file).list })
    exit 0
  end

  problems = files.flat_map { |file| ReadmeCheck.new(file).problems }
  puts problems
  puts "No broken files, links or commands in #{files.join(', ')}." if problems.empty?
  exit(problems.empty? ? 0 : 1)
end
