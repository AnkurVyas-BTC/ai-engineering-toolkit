#!/usr/bin/env ruby
# frozen_string_literal: true

# Finds queries that a Rails app runs again and again in one request or job,
# the usual sign of an N+1 problem.
#
#   ruby find_repeated_queries.rb [LOG] [--min COUNT]
#
# LOG is log/development.log by default. COUNT is how many times a query has to
# run to be reported, 5 by default. Two queries count as the same when only
# their values differ. Cached queries are left out, because they never reach
# the database. So are queries from outside a request or job, such as a console.
#
# Exit status: 0 clean, 1 problems found, 2 could not run. Needs Ruby 3.3.

require "optparse"

# One request or job, and the queries it ran.
class Work
  attr_reader :name, :queries
  attr_accessor :finished

  def initialize(name)
    @name = name
    @queries = Hash.new { |all, shape| all[shape] = { count: 0, places: Hash.new(0) } }
    @finished = false
  end

  def add(shape)
    @last = queries[shape]
    @last[:count] += 1
  end

  # Rails prints the line of code under the query when verbose_query_logs is on.
  def came_from(place) = @last && @last[:places][place] += 1

  def total = queries.values.sum { |query| query[:count] }
  def most = queries.values.map { |query| query[:count] }.max || 0
  def repeated(min) = queries.select { |_, query| query[:count] >= min }.sort_by { |_, query| -query[:count] }
end

class QueryLog
  COLOUR = /\e\[[\d;]*m/
  TAGS = /\A((?:\[[^\]]+\] )*)(.*)/m
  UNIQUE_TAG = /\[[^\]]*\h{8}-\h{4}-[^\]]*\]/
  QUERY = /\A\s*(?:(\S.*?) )?\(\d+(?:\.\d+)?ms\)\s+((?:SELECT|INSERT|UPDATE|DELETE|WITH)\b.*)\z/mi
  COMMENT = %r{\s*/\*.*?\*/\s*} # Rails adds these when query_log_tags is on.
  NOT_OURS = /\A(?:CACHE|SCHEMA|TRANSACTION|ActiveRecord::)/

  attr_reader :work

  def initialize(path)
    @work = []
    @current = {}
    @mixed = false
    File.foreach(path, chomp: true, encoding: "UTF-8") do |line|
      read(line.scrub.gsub(COLOUR, "").gsub(COMMENT, " "))
    end
  end

  # Two requests were being served at once and the log does not say which line
  # belongs to which.
  def mixed? = @mixed

  private

  def read(line)
    tags, text = line.match(TAGS).captures
    key = tags[UNIQUE_TAG]

    case text
    when /\AStarted (\w+) "([^"]*)"/ then start(key, "#{::Regexp.last_match(1)} #{path_shape(::Regexp.last_match(2))}")
    when /\APerforming (\S+) / then start(key, ::Regexp.last_match(1))
    when /\A(?:Completed \d|Performed )/ then finish(key)
    when /\A\s+↳ (.+?:\d+)/ then running(key)&.came_from(::Regexp.last_match(1))
    when QUERY then add_query(key, ::Regexp.last_match(1).to_s, ::Regexp.last_match(2))
    end
  end

  def running(key) = @current[key]&.then { |work| work unless work.finished }

  def add_query(key, name, sql)
    running(key)&.add(query_shape(sql)) unless name.match?(NOT_OURS)
  end

  def start(key, name)
    @work << (@current[key] = Work.new(name))
  end

  def finish(key)
    work = @current[key] or return
    @mixed = true if work.finished
    work.finished = true
  end

  def path_shape(path) = path.sub(/\?.*/, "").gsub(%r{/(?:\d+|\h{8}-[\h-]{27})(?=/|\z)}, "/:id")

  def query_shape(sql)
    sql.sub(/\s+\[\[.*\]\]\s*\z/, "").gsub(/'(?:[^']|'')*'/, "?").gsub(/\$\d+|\b\d+(?:\.\d+)?\b/, "?")
       .gsub(/\(\s*\?(?:\s*,\s*\?)*\s*\)/, "(?)").strip
  end
end

def stop(text)
  warn text
  exit 2
end

if $PROGRAM_NAME == __FILE__
  min = 5
  begin
    OptionParser.new { |options| options.on("--min COUNT", Integer) { |count| min = count } }.parse!
  rescue OptionParser::ParseError => e
    stop e.message
  end
  path = ARGV.first || "log/development.log"
  stop "#{path} does not exist" unless File.file?(path)

  log = QueryLog.new(path)
  stop "No queries in #{path}. Rails only logs them at debug level." if log.work.sum(&:total).zero?
  if log.mixed?
    warn "Some requests overlap in this log, so counts may be mixed up. " \
         "Add config.log_tags = [:request_id] and try again."
  end

  # The same page is often loaded many times. Its worst visit is enough.
  worst = log.work.group_by(&:name).values.map { |visits| visits.max_by(&:most) }.select { |work| work.most >= min }
  worst.sort_by { |work| -work.most }.each do |work|
    puts "#{work.name} ran #{work.total} queries"
    work.repeated(min).each do |shape, query|
      puts "  #{query[:count]} times  #{shape}"
      place = query[:places].max_by(&:last)&.first
      puts "#{' ' * "  #{query[:count]} times  ".size}#{place}" if place
    end
  end
  puts "No query ran #{min} times or more in one request or job (#{log.work.size} checked)." if worst.empty?
  exit(worst.empty? ? 0 : 1)
end
