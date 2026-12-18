# AI Support Ticket Triage (n8n + Gemini)

An n8n workflow that takes a support ticket on a webhook, has Gemini classify it into a
**category** and **severity** and draft a reply, logs every ticket to Google Sheets, and emails
an alert when a ticket is high severity or needs a human.

## Architecture

```
POST /webhook/ticket
        │
        ▼
┌──────────────┐   ┌───────────────┐   ┌──────────────────────┐   ┌────────────────────┐
│   Webhook    │──▶│  Gemini API   │──▶│ Validate & Fallback  │──▶│ Google Sheets      │
│ (name,email, │   │ gemini-2.5-   │   │ (JavaScript Code)    │   │ append "Ticket Log"│
│  message)    │   │ flash, JSON   │   │ schema check +       │   └─────────┬──────────┘
└──────────────┘   │ response mode │   │ safe defaults        │             │
                   └───────────────┘   └──────────────────────┘             ▼
                                                                ┌────────────────────────┐
                                                                │ IF severity = high     │
                                                                │  OR status=needs_human │
                                                                └──────┬──────────┬──────┘
                                                                  true │          │ false
                                                                       ▼          │
                                                               ┌─────────────┐    │
                                                               │ Gmail Alert │    │
                                                               └──────┬──────┘    │
                                                                      ▼           ▼
                                                               ┌──────────────────────┐
                                                               │ Respond to Webhook   │
                                                               │ {ticket_id, status,  │
                                                               │  category, severity} │
                                                               └──────────────────────┘
```

## Design decisions

- **Strict JSON output.** Gemini is called with `responseMimeType: application/json` and
  `temperature: 0.2`. The prompt fixes the schema:
  `category ∈ {billing, bug, login, account, other}`, `severity ∈ {low, medium, high}`, `summary`, `reply_draft`.
- **The model output is never trusted.** A JavaScript Code node parses the response and checks every field against
  the allowed values. Anything missing, malformed or out of range, or a Gemini API error, makes the ticket fall back to
  `status: needs_human` with a generic, safe reply. The pipeline never crashes on bad model output.
- **Prompt-injection guard.** The prompt tells the model to treat ticket text as untrusted data. The ticket text is
  JSON-escaped before it goes into the request body, so quotes or newlines in a ticket cannot break the request.
- **Human in the loop.** Both `high` severity tickets and `needs_human` tickets trigger an email alert.
- **Audit trail.** Every ticket, including fallbacks, is appended to Google Sheets with a `TKT-<timestamp>` ID.

## Setup

1. Run n8n locally (Node.js):
   ```bash
   npx n8n            # UI at http://localhost:5678
   ```
2. Create credentials in n8n:
   - **Header Auth** for Gemini: name `x-goog-api-key`, value = your key from Google AI Studio.
   - **Google Sheets OAuth2** and **Gmail OAuth2**: OAuth client from Google Cloud Console with redirect URI
     `http://localhost:5678/rest/oauth2-credential/callback`.
3. Create a Google Sheet with a tab named `Ticket Log` and these headers in row 1:
   `time | ticket_id | name | email | message | category | severity | summary | reply_draft | status`
4. Import `workflow.json`, select your credentials on the Gemini, Sheets and Gmail nodes, set the Sheet and the
   alert recipient, then save and activate.

## Usage

```bash
curl -X POST http://localhost:5678/webhook/ticket \
  -H "Content-Type: application/json" \
  -d '{"name":"Priya","email":"priya@example.com","message":"Dashboard crashes with 500 on Export CSV."}'
# → {"ticket_id":"TKT-...","status":"auto_triaged","category":"bug","severity":"high"}
```

Run the 10-ticket test suite (billing, bug, login, angry customer, Hinglish, empty message, very long
text, prompt injection, spam, duplicate):

```bash
bash test_tickets.sh http://localhost:5678/webhook/ticket
```

Results: [TEST_RESULTS.md](TEST_RESULTS.md).

## Security

No API keys, OAuth tokens or Sheet IDs are committed. `workflow.json` contains only placeholder credential
references; all secrets live in n8n's encrypted credential store. All test tickets are synthetic.

## Stack

n8n · Google Gemini API (gemini-2.5-flash) · Google Sheets API · Gmail API · JavaScript · Bash/curl
