# frozen_string_literal: true

class OverdueJob < ApplicationJob
  def perform(loan)
    LoanMailer.overdue(loan).deliver_now
  rescue ActiveRecord::RecordNotFound
    nil
  rescue StandardError => e
    Rails.logger.error(e.message)
  end
end
