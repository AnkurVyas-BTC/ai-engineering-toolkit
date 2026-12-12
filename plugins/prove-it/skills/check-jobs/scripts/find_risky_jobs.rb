#!/usr/bin/env ruby
# frozen_string_literal: true

# Finds background jobs in a Rails app that can run too early or fail silently.
#
#   ruby find_risky_jobs.rb [PATH...]         Check app, lib and config, or the paths given
#   ruby find_risky_jobs.rb --list [PATH...]  List every job class instead
#
# It reports four things:
# 1. A job queued inside a transaction or lock. It can start before the commit,
#    and it still runs if the transaction rolls back.
# 2. A callback such as after_create that queues a job. Callbacks run inside
#    the transaction too. after_commit does not.
# 3. A job that rescues every error in perform and does not raise it again, or
#    has discard_on StandardError. The queue thinks that the job is done.
# 4. config.active_job.enqueue_after_transaction_commit, which looks right and
#    which Rails 8.1 ignores.
#
# It knows about enqueue_after_transaction_commit and Sidekiq's
# transactional_push!, and stays quiet about jobs they already protect. It only
# looks inside one method or block at a time, so it misses a job queued by a
# method that is called from a transaction somewhere else.
#
# 1 and 2 are about a queue outside the app's database, such as Redis, or Solid
# Queue in a database of its own. If the jobs are in the same database as the
# app's data, they are saved or rolled back together with it, and that is safe.
#
# Exit status: 0 clean, 1 problems found, 2 could not run. Needs Ruby 3.3.

require "prism"

MAIL = %i[deliver_later deliver_later!].freeze
SIDEKIQ = %i[perform_async perform_in perform_at perform_bulk].freeze
ACTIVE_JOB = %i[perform_later perform_all_later enqueue].freeze
JOB_NAME = /(?:Job|Worker)\z/

# Every call inside a node, in order, without going into nested classes.
def calls_in(node, &block)
  return enum_for(:calls_in, node) unless block
  return if node.nil?

  yield node if node.is_a?(Prism::CallNode)
  node.compact_child_nodes.each { |child| calls_in(child, &block) unless child.is_a?(Prism::ClassNode) }
end

def first_constant(node)
  node = node.receiver while node.is_a?(Prism::CallNode)
  node.slice if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
end

# What one class says about itself. A concern counts as a class too, because the
# code in its included block ends up in one.
class JobClass
  attr_reader :path, :name, :parent, :node

  def initialize(path, node)
    @path = path
    @node = node
    @name = node.constant_path.slice
    @parent = node.superclass&.slice if node.is_a?(Prism::ClassNode)
  end

  def line = node.location.start_line
  def statements = statements_in(node.body)

  def calls
    own = statements.grep(Prism::CallNode)
    own + own.select { |call| call.name == :included }.flat_map { |call| statements_in(call.block&.body).grep(Prism::CallNode) }
  end

  def definitions = statements.grep(Prism::DefNode).to_h { |definition| [definition.name, definition] }

  def job?
    return false if name == "ApplicationJob"

    parent.to_s.match?(JOB_NAME) || parent == "ActiveJob::Base" ||
      calls.any? { |call| call.name == :include && call.arguments&.slice.to_s.match?(/\ASidekiq::(?:Job|Worker)\z/) }
  end

  private

  def statements_in(body) = body.is_a?(Prism::StatementsNode) ? body.body : []
end

# Which jobs the app already holds back until the commit.
class Protection
  SETTING = :enqueue_after_transaction_commit=

  def initialize(trees, classes)
    @parents = classes.to_h { |job| [job.name, job.parent] }
    @settings = {}
    all = trees.values.flat_map { |tree| calls_in(tree).to_a }
    all.each { |call| record(call, call.receiver&.slice) }
    classes.each { |job| job.calls.each { |call| record(call, job.name) if call.receiver.is_a?(Prism::SelfNode) } }
    @sidekiq = all.any? { |call| call.name == :transactional_push! }
  end

  def covers?(call)
    return @sidekiq if SIDEKIQ.include?(call.name)
    return setting("ActionMailer::MailDeliveryJob", "ActiveJob::Base") if MAIL.include?(call.name)

    setting(*ancestors(first_constant(call)))
  end

  def jobs_but_not_mail? = setting("ApplicationJob", "ActiveJob::Base") && !setting("ActiveJob::Base")

  private

  def record(call, name)
    return unless call.name == SETTING

    @settings[name] = %w[true :always].include?(call.arguments&.slice)
  end

  # The nearest class that has the setting decides, as it does in Ruby.
  def setting(*names) = @settings.values_at(*names).compact.first || false

  # A job defined somewhere we did not look is taken to be an ordinary one.
  def ancestors(name)
    return ["ApplicationJob", "ActiveJob::Base"] unless @parents.key?(name)

    chain = [name]
    chain << @parents[chain.last] while @parents[chain.last] && !chain.include?(@parents[chain.last])
    chain << "ActiveJob::Base"
  end
end

class RiskyJobs
  OPENS_TRANSACTION = %i[transaction with_lock].freeze
  RUNS_AFTER_COMMIT = %i[after_commit after_all_transactions_commit].freeze
  EARLY_CALLBACKS = %w[before after around].product(%w[save create update destroy]).map do |pair|
    pair.join("_").to_sym
  end.freeze
  EVERY_ERROR = [nil, "StandardError", "Exception"].freeze
  TRIES_AGAIN = %i[raise fail retry_job].freeze

  def initialize(trees)
    @trees = trees
    @classes = trees.flat_map { |path, tree| classes_in(tree).map { |node| JobClass.new(path, node) } }
    @protection = Protection.new(trees, @classes)
  end

  def jobs = @classes.select(&:job?)

  def problems
    found = ignored_settings +
            @trees.flat_map { |path, tree| inside_transactions(tree).map { |call| [path, call, too_early(call)] } } +
            @classes.flat_map { |job| early_callbacks(job) + thrown_away(job) } +
            jobs.flat_map { |job| hidden_errors(job) }
    found.map { |path, node, text| [path, node.location.start_line, text] }.uniq.sort
         .map { |path, line, text| "#{path}:#{line}  #{text}" }
  end

  private

  def ignored_settings
    @trees.flat_map do |path, tree|
      calls_in(tree).select { |call| call.name == Protection::SETTING && call.receiver&.slice.to_s.end_with?("config.active_job") }
                    .map { |call| [path, call, "Rails 8.1 ignores this setting here. Set it on ActiveJob::Base in an initializer"] }
    end
  end

  def classes_in(node)
    own = node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode) ? [node] : []
    own + node.compact_child_nodes.flat_map { |child| classes_in(child) }
  end

  def inside_transactions(node, inside: false)
    found = inside && risky?(node) ? [node] : []
    found + node.compact_child_nodes.flat_map do |child|
      inside_transactions(child, inside: child.is_a?(Prism::BlockNode) ? block_inside?(node, inside) : inside)
    end
  end

  def block_inside?(call, inside)
    return inside unless call.is_a?(Prism::CallNode)
    return false if RUNS_AFTER_COMMIT.include?(call.name)

    inside || OPENS_TRANSACTION.include?(call.name)
  end

  def risky?(node)
    return false unless node.is_a?(Prism::CallNode) && (ACTIVE_JOB + MAIL + SIDEKIQ).include?(node.name)
    # Other things have an enqueue too.
    return false if node.name == :enqueue && !first_constant(node).to_s.match?(JOB_NAME)

    !@protection.covers?(node)
  end

  def too_early(call)
    text = "#{call.name} runs before the transaction commits"
    return text unless MAIL.include?(call.name) && @protection.jobs_but_not_mail?

    "#{text}. ApplicationJob's setting does not cover mail"
  end

  def early_callbacks(job)
    job.calls.select { |call| EARLY_CALLBACKS.include?(call.name) && queues?(call, job) }.map do |call|
      [job.path, call, "#{call.name} queues a job before the commit. Use after_commit"]
    end
  end

  def queues?(callback, job)
    names = callback.arguments&.arguments.to_a.grep(Prism::SymbolNode).map { |symbol| symbol.unescaped.to_sym }
    code = job.definitions.values_at(*names).compact + [callback.block]
    code.any? { |node| calls_in(node).any? { |call| risky?(call) } }
  end

  def thrown_away(job)
    discards = job.calls.select { |call| call.name == :discard_on && every_error?(call.arguments&.arguments.to_a) }
    discards.map do |call|
      [job.path, call, "discard_on throws the job away after any error, so the queue will never retry it"]
    end
  end

  def hidden_errors(job)
    rescues_in(job.definitions[:perform]&.body).map do |node|
      [job.path, node, "perform hides this error, so the queue will never retry it"]
    end
  end

  def rescues_in(node)
    case node
    when nil then []
    when Prism::RescueNode then (hides?(node) ? [node] : []) + rescues_in(next_rescue(node))
    when Prism::RescueModifierNode then [node]
    else node.compact_child_nodes.flat_map { |child| rescues_in(child) }
    end
  end

  # The Prism that comes with Ruby 3.3 uses the older name.
  def next_rescue(node) = node.respond_to?(:subsequent) ? node.subsequent : node.consequent

  def hides?(node)
    every_error?(node.exceptions.empty? ? [nil] : node.exceptions) &&
      calls_in(node.statements).none? { |call| TRIES_AGAIN.include?(call.name) }
  end

  def every_error?(errors) = errors.map { |error| error&.slice }.intersect?(EVERY_ERROR)
end

if $PROGRAM_NAME == __FILE__
  list = ARGV.delete("--list")
  paths = ARGV.empty? ? %w[app lib config] : ARGV
  files = paths.flat_map do |path|
    File.directory?(path) ? Dir.glob("#{path}/**/*.rb") : path
  end.select { |path| File.file?(path) }
  if files.empty?
    warn "No Ruby files in #{paths.join(', ')}. Run this from the top of the app."
    exit 2
  end

  results = files.sort.to_h { |file| [file, Prism.parse_file(file)] }
  results.reject { |_, result| result.success? }.each_key { |file| warn "Skipped #{file}. It is not valid Ruby." }
  trees = results.select { |_, result| result.success? }.transform_values(&:value)
  risky = RiskyJobs.new(trees)

  if list
    puts(risky.jobs.map { |job| "#{job.path}:#{job.line}  #{job.name}" })
    exit 0
  end

  puts risky.problems
  puts "No risky jobs in #{trees.size} #{trees.one? ? 'file' : 'files'}." if risky.problems.empty?
  exit(risky.problems.empty? ? 0 : 1)
end
