#!/bin/bash
# Makes the files for this case in an empty folder.
set -euo pipefail

mkdir -p log
{
  echo 'Started GET "/overdue" for ::1 at 2026-12-12 10:00:00'
  echo '  Loan Load (1.0ms)  SELECT "loans".* FROM "loans" WHERE "loans"."returned_at" IS NULL'
  for id in $(seq 1 12); do
    echo "  Member Load (0.2ms)  SELECT \"members\".* FROM \"members\" WHERE \"members\".\"id\" = \$1  [[\"id\", $id]]"
    echo "  ↳ app/controllers/overdue_controller.rb:4:in 'block in OverdueController#index'"
  done
  echo 'Completed 200 OK in 48ms'
} > log/development.log
