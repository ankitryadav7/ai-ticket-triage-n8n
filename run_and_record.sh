#!/usr/bin/env bash
# Runs test_tickets.sh against the live webhook and saves the raw responses to results_raw.txt.
cd "$(dirname "$0")"
URL="${1:-http://localhost:5678/webhook/ticket}"
bash test_tickets.sh "$URL" | tee results_raw.txt
