# frozen_string_literal: true

class Loan < ApplicationRecord
  after_create :tell_member
  after_commit :update_shelf

  def self.lend(copy, member)
    transaction do
      copy.update!(on_loan: true)
      loan = create!(copy:, member:)
      OverdueJob.set(wait_until: loan.due_on).perform_later(loan)
      LoanMailer.receipt(loan).deliver_later
    end
  end

  private

  def tell_member = SmsWorker.perform_async(id)
  def update_shelf = ShelfWorker.perform_async(copy_id)
end
