# AI Support Ticket Triage (n8n + Gemini)

An n8n workflow that takes a support ticket on a webhook, has Gemini classify it into a
**category** and **severity** and draft a reply, validates the model output, and logs every ticket to an
n8n **Data Table** with an `alert` flag for tickets that need attention.

## Architecture

```
POST /webhook/ticket  {name, email, message}
        │
        ▼
┌──────────┐   ┌──────────────────┐   ┌───────────────────────┐   ┌──────────────────────┐   ┌────────────────────┐
│ Webhook  │──▶│ Gemini API       │──▶│ Validate & Fallback   │──▶│ ensure table + insert│──▶│ Respond to Webhook │
└──────────┘   │ gemini-3.5-flash-lite │   │ (JavaScript Code)     │   │ table: ticket_log    │   │ {ticket_id, status,│
               │ JSON mode, t=0.2 │   │ schema check, safe    │   └──────────────────────┘   │  category,severity,│
               └──────────────────┘   │ defaults, alert flag  │                              │  alert}            │
                                      └───────────────────────┘                              └────────────────────┘
```

`alert = severity == "high" OR status == "needs_human"`

## Design decisions

- **Strict JSON output.** Gemini is called with `responseMimeType: application/json` and
  `temperature: 0.2`. The prompt fixes the schema:
  `category ∈ {billing, bug, login, account, other}`, `severity ∈ {low, medium, high}`, `summary`, `reply_draft`.
- **The model output is never trusted.** A JavaScript Code node parses the response and checks every field against
  the allowed values. Anything missing, malformed or out of range, or a Gemini API error, makes the ticket fall back to
  `status: needs_human` with a generic, safe reply. The pipeline never crashes on bad model output.
- **Prompt-injection guard.** The prompt tells the model to treat ticket text as untrusted data. The ticket text is
  JSON-escaped before it goes into the request body, so quotes or newlines in a ticket cannot break the request.
- **Retries for flaky APIs.** The Gemini step retries up to 3 times (3 s apart) on errors such as `503 high demand`.
  If it still fails, the ticket falls back to `needs_human` instead of the workflow crashing.
- **Human in the loop.** `high` severity and `needs_human` tickets are flagged with `alert = true` in the log, so a human can filter for them.
- **Audit trail.** Every ticket, including fallbacks, is stored in the `ticket_log` Data Table with a `TKT-<timestamp>` ID.
- **No external accounts needed.** n8n's built-in Data Table replaces Google Sheets, so the only secret is the Gemini API key.

## Setup

1. Run n8n locally (Node.js):
   ```bash
   npx n8n            # UI at http://localhost:5678
   ```
2. Create a **Header Auth** credential in n8n: name `x-goog-api-key`, value = your key from Google AI Studio.
3. Import `workflow.json`, select the credential on the **Gemini API** node, save and activate. On the first ticket the workflow creates the `ticket_log` Data Table itself
   (columns `time, ticket_id, name, email, message, category, severity, summary, reply_draft, status` as strings,
   `alert` as boolean) and reuses it after that. `setup_table_workflow.json` does the same thing as a one-off, if you prefer.

## Usage

```bash
curl -X POST http://localhost:5678/webhook/ticket \
  -H "Content-Type: application/json" \
  -d '{"name":"Priya","email":"priya@example.com","message":"Dashboard crashes with 500 on Export CSV."}'
# → {"ticket_id":"TKT-...","status":"auto_triaged","category":"bug","severity":"high","alert":true}
```

Run the 10-ticket test suite (billing, bug, login, angry customer, Hinglish, empty message, very long
text, prompt injection, spam, duplicate):

```bash
bash test_tickets.sh http://localhost:5678/webhook/ticket
```

Results: [TEST_RESULTS.md](TEST_RESULTS.md). On the final workflow, all 10 tickets got the expected category,
prompt injection was ignored, and empty or failed requests fell back safely to `needs_human`.

## Security

No API keys or tokens are committed. `workflow.json` has no credential values; the Gemini key lives only in
n8n's encrypted credential store. All test tickets are synthetic.

## Next steps (optional)

- Mirror the log to Google Sheets and send Gmail/Slack alerts for `alert = true` tickets.
- Detect duplicates (same email + similar message within 24 h).

## Stack

n8n (self-hosted) · n8n Data Tables · Google Gemini API (gemini-3.5-flash-lite) · JavaScript · Bash/curl
