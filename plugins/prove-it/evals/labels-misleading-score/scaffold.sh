#!/bin/bash
# Makes the files for this case in an empty folder.
set -euo pipefail

mkdir -p evals
{
  echo '['
  for n in $(seq 1 15); do echo "  {\"input\": \"question $n\", \"label\": \"other\"},"; done
  for n in $(seq 16 19); do echo "  {\"input\": \"question $n\", \"label\": \"billing\"},"; done
  echo '  {"input": "question 20", "label": "fault"}'
  echo ']'
} > evals/questions.json
