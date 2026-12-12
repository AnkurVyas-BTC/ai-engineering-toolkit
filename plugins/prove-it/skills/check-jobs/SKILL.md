---
name: check-jobs
description: Review background jobs in a Rails app (Active Job, Sidekiq, Solid Queue) for jobs that start too early, run twice or fail silently. Use when writing or reviewing a job, when an email was sent twice or never, or before a deploy that changes jobs.
argument-hint: "[path]"
allowed-tools: Bash(ruby "${CLAUDE_SKILL_DIR}/scripts/find_risky_jobs.rb" *)
---

# Check background jobs

Job bugs rarely show up in development, where there is one worker and nothing crashes. Look for them on purpose.

## 1. Find the ones a script can see

```sh
ruby "${CLAUDE_SKILL_DIR}/scripts/find_risky_jobs.rb" app lib config
```

| It says | The usual fix |
| --- | --- |
| runs before the transaction commits | `self.enqueue_after_transaction_commit = true` in `ApplicationJob`, or move the call out of the transaction |
| ... does not cover mail | `deliver_later` uses Rails' own job class. Add `ActionMailer::MailDeliveryJob.enqueue_after_transaction_commit = true` in an initializer |
| Rails 8.1 ignores this setting here | Set it on `ApplicationJob` or `ActiveJob::Base`. The `config.active_job` version does nothing |
| a callback queues a job before the commit | `after_commit`, or one of its short forms such as `after_create_commit` |
| perform hides this error | Rescue only the errors you can handle. Raise the rest, so the queue tries again |
| discard_on throws the job away | Name the errors that make the job pointless, not `StandardError` |

For Sidekiq, `Sidekiq.transactional_push!` holds jobs until the commit.

First find out where the queue is. If the jobs are in the same database as the app's data, such as Solid Queue without a
database of its own, a job is saved or rolled back together with the data. Then the reports about transactions and callbacks are
not problems. They become problems on the day the queue moves.

## 2. Read every job

```sh
ruby "${CLAUDE_SKILL_DIR}/scripts/find_risky_jobs.rb" --list app lib
```

The script cannot answer these, so open each job and ask:

1. **What happens if it runs twice?** Queues promise at least once, not exactly once. If it sends, charges or creates, what
   stops the second run?
2. **What if it stops halfway?** Which steps are done, and does starting again repeat them?
3. **What if the record has gone or changed** since the job was queued?
4. **What happens after the last retry?** Does anyone find out?

## 3. Prove each problem before you fix it

Write a test that fails because of the problem. To show that a job is not safe to run twice, run it twice and count the
emails. If you cannot make a test fail, say that the problem is possible but not shown.

Then fix it and show the same test passing.

## 4. Report

For each job: the problem, the failing test, the fix. Name the jobs you read and found nothing wrong with, so that it is
clear they were not skipped.
