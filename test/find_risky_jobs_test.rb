# frozen_string_literal: true

require "test_helper"

class FindRiskyJobsTest < TestCase
  SAFE_BASE = "class ApplicationJob < ActiveJob::Base\n  self.enqueue_after_transaction_commit = true\nend\n"

  test "finds a job queued inside a transaction or a lock" do
    result = jobs("app/models/order.rb" => <<~RUBY)
      class Order
        def pay
          transaction do
            save!
            ReceiptJob.perform_later(self)
          end
          with_lock { ReceiptJob.set(wait: 5).perform_later(self) }
          ReceiptJob.perform_later(self)
        end
      end
    RUBY

    assert_equal 1, result.status
    assert_equal ["app/models/order.rb:5  perform_later runs before the transaction commits",
                  "app/models/order.rb:7  perform_later runs before the transaction commits"], result.lines
  end

  test "knows that enqueue queues a job too, but only on a job" do
    result = jobs("app/models/order.rb" => <<~RUBY)
      Order.transaction do
        ReceiptJob.new(1).enqueue
        ReceiptJob.new(1).enqueue(wait: 5)
        printer.enqueue(1)
        Printer.enqueue(1)
      end
    RUBY

    assert_equal %w[2 3], line_numbers(result)
  end

  test "trusts ApplicationJob's setting for perform_later, but not for mail or Sidekiq" do
    result = jobs("app/jobs/application_job.rb" => SAFE_BASE, "app/models/order.rb" => <<~RUBY)
      Order.transaction do
        ReceiptJob.perform_later(1)
        OrderMailer.receipt(1).deliver_later
        SyncWorker.perform_async(1)
        ReceiptJob.new(1).enqueue
      end
    RUBY

    assert_equal ["app/models/order.rb:3  deliver_later runs before the transaction commits. " \
                  "ApplicationJob's setting does not cover mail",
                  "app/models/order.rb:4  perform_async runs before the transaction commits"], result.lines
  end

  test "trusts the setting when mail has it too" do
    setting = "ActionMailer::MailDeliveryJob.enqueue_after_transaction_commit = true\n"
    result = jobs("config/initializers/mail.rb" => setting,
                  "app/models/order.rb" => "Order.transaction { OrderMailer.receipt(1).deliver_later }\n")

    assert_equal 0, result.status
  end

  test "finds callbacks that queue before the commit, by name or in a block" do
    result = jobs("app/models/order.rb" => <<~RUBY)
      class Order < ApplicationRecord
        after_create :send_receipt
        after_save { SyncJob.perform_later(self) }
        around_update :send_receipt
        after_commit :send_receipt
        after_create_commit { SyncJob.perform_later(self) }
        after_update :touch_parent

        private

        def send_receipt = ReceiptJob.perform_later(self)
        def touch_parent = parent.touch
      end
    RUBY

    assert_equal ["app/models/order.rb:2  after_create queues a job before the commit. Use after_commit",
                  "app/models/order.rb:3  after_save queues a job before the commit. Use after_commit",
                  "app/models/order.rb:4  around_update queues a job before the commit. Use after_commit"], result.lines
  end

  test "finds callbacks in a concern" do
    result = jobs("app/models/concerns/receipts.rb" => <<~RUBY)
      module Receipts
        extend ActiveSupport::Concern

        included do
          after_create :send_receipt
          after_commit :send_receipt
        end

        def send_receipt = ReceiptJob.perform_later(self)
      end
    RUBY

    assert_equal ["app/models/concerns/receipts.rb:5  after_create queues a job before the commit. Use after_commit"],
                 result.lines
  end

  test "follows the setting through parent classes, and lets one job turn it off" do
    classes = <<~RUBY
      class BaseSyncJob < ApplicationJob; end
      class SyncJob < BaseSyncJob; end
      class EagerJob < ApplicationJob
        self.enqueue_after_transaction_commit = false
      end
      class LooseJob < ActiveJob::Base; end
    RUBY
    order = <<~RUBY
      Order.transaction do
        SyncJob.perform_later
        EagerJob.perform_later
        LooseJob.perform_later
        OtherGem::Job.perform_later
      end
    RUBY
    result = jobs("app/jobs/application_job.rb" => SAFE_BASE, "app/jobs/jobs.rb" => classes, "app/models/order.rb" => order)

    assert_equal %w[3 4], line_numbers(result)
  end

  test "does not go round in circles when two classes name each other as parent" do
    result = jobs("app/a.rb" => "class AJob < BJob; end\nclass BJob < AJob; end\nOrder.transaction { AJob.perform_later }\n")

    assert_equal %w[3], line_numbers(result)
  end

  test "understands settings for the whole app and for Sidekiq" do
    result = jobs("config/initializers/jobs.rb" => "ActiveJob::Base.enqueue_after_transaction_commit = true\n",
                  "config/initializers/sidekiq.rb" => "Sidekiq.transactional_push!\n",
                  "app/order.rb" => "Order.transaction { AJob.perform_later; Mail.a.deliver_later; B.perform_async }\n")

    assert_equal 0, result.status
  end

  test "does not trust the config setting that Rails 8.1 ignores" do
    result = jobs("config/application.rb" => "config.active_job.enqueue_after_transaction_commit = true\n",
                  "app/order.rb" => "Order.transaction { AJob.perform_later }\n")

    assert_includes_all result.output, "app/order.rb:1", "config/application.rb:1  Rails 8.1 ignores this setting here. " \
                                                         "Set it on ActiveJob::Base in an initializer"
  end

  test "knows that code handed to after_commit runs after the commit" do
    result = jobs("app/order.rb" => <<~RUBY)
      Order.transaction do
        ActiveRecord.after_all_transactions_commit { AJob.perform_later }
        items.each { |item| AJob.perform_later(item) }
      end
    RUBY

    assert_equal %w[3], line_numbers(result)
  end

  test "finds a job that hides its own errors" do
    result = jobs("app/jobs/sync_job.rb" => <<~RUBY)
      class SyncJob < ApplicationJob
        def perform(id)
          call(id)
        rescue Timeout::Error
          retry_job wait: 60
        rescue KeyError => e
          raise Broken, e.message
        rescue StandardError => e
          Rails.logger.error(e)
        end

        def helper
          call
        rescue StandardError
          nil
        end
      end

      class NotAJob
        def perform
          call
        rescue StandardError
          nil
        end
      end
    RUBY

    assert_equal ["app/jobs/sync_job.rb:8  perform hides this error, so the queue will never retry it"], result.lines
  end

  test "finds an error that is hidden deeper inside perform" do
    result = jobs("app/jobs/sync_job.rb" => <<~RUBY)
      class SyncJob < ApplicationJob
        def perform(ids)
          begin
            call(ids)
          rescue => e
            log(e)
          end
          ids.each do |id|
            call(id)
          rescue StandardError
            next
          end
          call(1) rescue nil
          begin
            call(2)
          rescue KeyError
            nil
          end
        end
      end
    RUBY

    assert_equal %w[5 10 13], line_numbers(result)
    assert_equal 3, result.output.scan("perform hides this error").size
  end

  test "finds a job that is thrown away after any error" do
    result = jobs("app/jobs/sync_job.rb" => <<~RUBY)
      class SyncJob < ApplicationJob
        discard_on ActiveJob::DeserializationError
        discard_on KeyError, StandardError
      end
    RUBY

    assert_equal ["app/jobs/sync_job.rb:3  discard_on throws the job away after any error, so the queue will never retry it"],
                 result.lines
  end

  test "reads Sidekiq jobs too" do
    result = jobs("app/sidekiq/sync.rb" => <<~RUBY)
      class Sync
        include Sidekiq::Job
        def perform(id)
          call(id)
        rescue => e
          puts e
        end
      end
    RUBY

    assert_includes result.output, "app/sidekiq/sync.rb:5  perform hides this error"
  end

  test "lists every job so each can be read, even when nothing is wrong" do
    result = jobs({ "app/jobs/a_job.rb" => "class AJob < ApplicationJob\n  def perform(id) = id\nend\n",
                    "app/jobs/application_job.rb" => SAFE_BASE }, "--list")

    assert_equal ["app/jobs/a_job.rb:1  AJob\n", 0], [result.output, result.status]
  end

  test "says how many files it read when all is well" do
    result = jobs("app/jobs/a_job.rb" => "class AJob < ApplicationJob\nend\n")

    assert_equal ["No risky jobs in 1 file.\n", 0], [result.output, result.status]
  end

  test "carries on past a file it cannot read as Ruby, and says so" do
    result = jobs("app/a.rb" => "class (", "app/b.rb" => "Order.transaction { AJob.perform_later }\n")

    assert_includes result.output, "app/b.rb:1"
    assert_includes result.error, "Skipped app/a.rb"
  end

  test "stops when there are no Ruby files" do
    assert_equal 2, jobs({}).status
  end

  private

  def jobs(files, *)
    files.each { |path, text| write(path, text) }
    check("check-jobs", "find_risky_jobs.rb", *)
  end

  def line_numbers(result) = result.lines.map { |line| line[/:(\d+)  /, 1] }
end
