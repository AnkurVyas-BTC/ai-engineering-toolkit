#!/bin/bash
# Makes the files for this case in an empty folder.
set -euo pipefail

mkdir -p app/jobs app/models
cat > app/jobs/application_job.rb <<'RUBY'
class ApplicationJob < ActiveJob::Base
  self.enqueue_after_transaction_commit = true
end
RUBY
cat > app/models/loan.rb <<'RUBY'
class Loan < ApplicationRecord
  def self.lend(copy, member)
    transaction do
      copy.update!(on_loan: true)
      loan = create!(copy:, member:)
      LoanMailer.receipt(loan).deliver_later
    end
  end
end
RUBY
