#!/usr/bin/env ruby
# frozen_string_literal: true

# Checks a labelled test set for an AI feature, before anyone trusts a score.
#
#   ruby check_labels.rb FILE [--input FIELD] [--label FIELD]
#
# FILE is YAML, JSON, JSON Lines or CSV. Usual field names are found without
# help. Use a dot for a field inside another, such as --label want.tone.
#
# If most answers are different, they are read as free text. Then it only looks
# for gaps and repeated inputs.
#
# Exit status: 0 clean, 1 problems found, 2 could not run. Needs Ruby 3.3.

require "date"
require "json"
require "optparse"
require "yaml"

class LabelledSet
  class Unusable < StandardError; end

  Case = Data.define(:number, :input, :labels)

  INPUTS = %w[input inputs prompt message question text].freeze
  LABELS = %w[label labels expected expected_output category answer].freeze

  attr_reader :cases

  def initialize(path, input: nil, label: nil)
    rows = read(path)
    raise Unusable, "#{path} has no cases" if rows.empty?

    input ||= usual_field(rows, INPUTS)
    label ||= usual_field(rows, LABELS)
    raise Unusable, "Name the fields with --input and --label. #{what_it_has(rows)}" unless input && label

    [input, label].each do |field|
      raise Unusable, "No case has #{field}. #{what_it_has(rows)}" if rows.all? { |row| value_in(row, field).nil? }
    end

    @cases = rows.each_with_index.map do |row, index|
      Case.new(number: index + 1, input: tidy(value_in(row, input)), labels: labels_in(row, label))
    end
  end

  # One entry for each thing being labelled, such as category and priority.
  def label_names = cases.flat_map { |test| test.labels.keys }.uniq

  private

  def read(path)
    data = parse(path)
    data = data.values.find { |value| value.is_a?(Array) } if data.is_a?(Hash)
    Array(data).grep(Hash)
  rescue JSON::ParserError, Psych::Exception, SystemCallError => e
    raise Unusable, "Cannot read #{path}: #{e.message.lines.first.strip}"
  end

  def parse(path)
    case File.extname(path)
    when ".yml", ".yaml" then YAML.safe_load_file(path, permitted_classes: [Date, Time, Symbol], aliases: true)
    when ".json" then JSON.parse(text(path))
    when ".jsonl" then text(path).lines.reject { |line| line.strip.empty? }.map { |line| JSON.parse(line) }
    when ".csv" then parse_csv(path)
    else raise Unusable, "Use a YAML, JSON, JSON Lines or CSV file."
    end
  end

  # Newer versions of Ruby have csv as a gem, so it is only loaded when needed.
  def parse_csv(path)
    require "csv"
    CSV.parse(text(path), headers: true).map(&:to_h)
  rescue LoadError
    raise Unusable, "Reading a CSV file needs the csv gem. Run: gem install csv"
  rescue CSV::MalformedCSVError => e
    raise Unusable, "Cannot read #{path}: #{e.message}"
  end

  # Excel puts an invisible mark at the start of a file.
  def text(path) = File.read(path, encoding: "bom|utf-8")

  def fields(rows) = rows.flat_map(&:keys).uniq
  def what_it_has(rows) = "It has: #{fields(rows).join(', ')}"
  def usual_field(rows, names) = names.find { |name| fields(rows).include?(name) }
  def tidy(value) = value.to_s.strip.empty? ? nil : value.to_s.split.join(" ")

  def value_in(row, field) = field.split(".").reduce(row) { |value, key| value[key] if value.is_a?(Hash) }

  def labels_in(row, field)
    value = value_in(row, field)
    # Other cases decide which labels this one lacks. They may have several.
    return {} if value.nil?

    value.is_a?(Hash) ? value.transform_values { |label| tidy(label) } : { field => tidy(value) }
  end
end

class LabelReport
  TOO_COMMON = 0.6
  TOO_FEW = 3

  def initialize(set)
    @cases = set.cases
    @names = set.label_names
  end

  def facts
    low, high = range(0.9)
    ["#{amount(@cases.size, 'case')}. Each one is worth #{(100.0 / @cases.size).round(1)} points.",
     *@names.map { |name| spread(name) },
     "A score of 90% on this many cases could really be anything from #{low}% to #{high}%."]
  end

  def problems
    labels = @names.reject { |name| free_text?(name) }
    gaps + repeats + labels.flat_map { |name| too_common(name) + too_rare(name) + spelled_twice(name) }
  end

  private

  def amount(number, thing) = "#{number} #{thing}#{'s' unless number == 1}"
  def counts(name) = @cases.filter_map { |test| test.labels[name] }.tally
  def top(name) = counts(name).min_by { |label, count| [-count, label] } || ["", 0]
  def share(count) = count.fdiv(@cases.size)

  def free_text?(name) = @cases.size >= 10 && share(counts(name).size) > 0.5

  def spread(name)
    if free_text?(name)
      return "#{name}: #{counts(name).size} different answers, so these are read as free text and not as labels."
    end

    listed = counts(name).sort_by do |label, count|
      [-count, label]
    end.map { |label, count| "#{label} #{count}" }.join(", ")
    "#{name}: #{listed}. Always answering \"#{top(name).first}\" would score #{(share(top(name).last) * 100).round}%."
  end

  # Wilson's 95% interval. It stays sensible for small sets and high scores.
  def range(score)
    z = 1.96
    n = @cases.size
    middle = score + ((z**2) / (2 * n))
    spread = z * Math.sqrt((score * (1 - score) / n) + ((z**2) / (4 * (n**2))))
    [middle - spread, middle + spread].map { |edge| (edge / (1 + ((z**2) / n)) * 100).round }
  end

  def gaps
    @cases.flat_map do |test|
      missing = test.input ? [] : ["input"]
      missing += @names.reject { |name| test.labels[name] }
      missing.map { |field| "Case #{test.number} has no #{field}" }
    end
  end

  def repeats
    @cases.select(&:input).group_by { |test| test.input.downcase }.values.reject(&:one?).map do |same|
      differ = " but different labels" if same.map(&:labels).uniq.size > 1
      "Cases #{same.map(&:number).join(' and ')} have the same input#{differ}"
    end
  end

  def too_common(name)
    label, count = top(name)
    return [] if share(count) <= TOO_COMMON

    ["#{(share(count) * 100).round}% of cases have the #{name} \"#{label}\". " \
     "A program that never reads the input scores that much"]
  end

  def too_rare(name)
    return [] if @cases.size < 10

    counts(name).select { |_, count| count < TOO_FEW }.map do |label, count|
      have = count == 1 ? "has" : "have"
      "Only #{amount(count, 'case')} #{have} the #{name} \"#{label}\". Too few to learn anything from"
    end
  end

  def spelled_twice(name)
    counts(name).keys.group_by { |label| label.downcase.gsub(/[\s_-]+/, " ") }.values.reject(&:one?).map do |labels|
      "#{labels.map { |label| "\"#{label}\"" }.join(' and ')} look like the same #{name}"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  options = {}
  begin
    OptionParser.new do |parser|
      parser.on("--input FIELD") { |field| options[:input] = field }
      parser.on("--label FIELD") { |field| options[:label] = field }
    end.parse!
    raise LabelledSet::Unusable, "Give a file: ruby check_labels.rb FILE" if ARGV.empty?

    report = LabelReport.new(LabelledSet.new(ARGV.first, **options))
  rescue OptionParser::ParseError, LabelledSet::Unusable => e
    warn e.message
    exit 2
  end

  puts report.facts, report.problems
  puts "Nothing looks wrong." if report.problems.empty?
  exit(report.problems.empty? ? 0 : 1)
end
