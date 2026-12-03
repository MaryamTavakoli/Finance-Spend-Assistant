# Finance Spend Assistant

A web app where finance analysts ask questions in plain English about vendor invoices,
the vendor master and the procurement policy. An AI agent answers by running SQL on the data
and reading the policy, and every answer shows what it is based on: the policy sections it
cites and the exact SQL queries and rows behind every number.

## Features

- **Questions in plain English**, for example *"Which EUR invoices of 1,000 or more have no
  purchase order?"* or *"Who needs to approve an invoice of EUR 60,000?"*
- **Traceable answers:** the cited policy sections (quoted from the document) and every SQL
  query with its result table.
- **Answer checks:** a warning appears if the answer contains a number that no query returned,
  or cites a policy section that doesn't exist.
- **Read-only data access:** the agent can only run single `SELECT` queries on the two tables.
- **Summary panel** with spend totals, computed with plain SQL (no AI).
- **Built for many users:** an AI waiting line, per-user limits, retries and clear error messages.

## Tech stack

| Part | Technology |
|---|---|
| Frontend | React, built with Vite |
| Backend | FastAPI (Python 3.12), served by Uvicorn |
| Database | DuckDB, in memory, loaded from CSV files at startup |
| AI | LangChain agent with OpenAI `gpt-5` |
| Packaging | Docker (one image with the backend and the built frontend) |

## Project structure

```
.
├── backend/
│   ├── main.py            # Web API: /ask, /summary, /health; serves the built React page
│   ├── agent.py           # AI agent: prompt, SQL tool, answer checks
│   ├── database.py        # Loads the CSVs into DuckDB, locks it, runs guarded SELECT queries
│   ├── eval.py            # Answer-quality test with known correct answers (calls OpenAI)
│   ├── load_test.py       # Simulates many users at once (use with FAKE_AI=1)
│   └── .env.example       # Template for backend/.env (settings and API key)
├── frontend/
│   ├── src/
│   │   ├── api.js         # The only file that calls the backend
│   │   ├── App.jsx        # The page: questions, answers, loading and errors
│   │   ├── SummaryPanel.jsx
│   │   ├── AnswerCard.jsx # One answer with its evidence
│   │   └── DataTable.jsx  # Draws a query result as a table
│   └── vite.config.js     # Dev server; forwards /ask and /summary to the backend
├── data/
│   ├── invoices_2025_clean.csv
│   ├── vendor_master.csv
│   └── procurement_policy.md
├── notebooks/
│   └── finance_agent.ipynb  # Prototype where the pipeline was built step by step
├── Dockerfile
├── requirements.txt         # Python packages for the app
└── requirements-dev.txt     # Same, plus notebook support
```

## Getting started

### Prerequisites

- An **OpenAI API key** with access to `gpt-5`
- **Either** [Docker](https://docs.docker.com/get-docker/) (simplest)
- **Or**, to run without Docker: Python 3.12, [uv](https://docs.astral.sh/uv/) (or pip) and Node.js 20.19 or later

### 1. Clone and configure

```bash
git clone https://github.com/MaryamTavakoli/Finance-Spend-Assistant.git
cd Finance-Spend-Assistant
cp backend/.env.example backend/.env
```

Open `backend/.env` and replace `your-key-here` with your OpenAI API key.
This file is listed in `.gitignore` and `.dockerignore`, so it is never committed or copied into the image.

### 2a. Run with Docker

```bash
docker build -t finance-assistant .
docker run --rm -p 8000:8000 --env-file backend/.env finance-assistant
```

Open http://localhost:8000. Stop the app with `Ctrl+C`.

### 2b. Run without Docker (development)

Backend, in one terminal:

```bash
uv venv .venv --python 3.12
source .venv/bin/activate            # Windows: .venv\Scripts\activate
uv pip install -r requirements-dev.txt
cd backend
python -m uvicorn main:app --reload --port 8000
```

Frontend, in a second terminal:

```bash
cd frontend
npm install
npm run dev
```

Open http://localhost:5173. The Vite dev server forwards `/ask` and `/summary` to the backend
on port 8000, and both servers reload automatically when you change the code.

To serve the built page from FastAPI instead (as in Docker), run `npm run build` in `frontend/`,
then open http://localhost:8000.

## Configuration

All settings are environment variables. Locally they are read from `backend/.env`; in Docker
they are passed with `--env-file`; on a cloud platform they are set in its settings (put the API
key in the platform's secret store).

| Variable | Default | Meaning |
|---|---|---|
| `OPENAI_API_KEY` | (required) | Your OpenAI API key |
| `MAX_AI_AT_ONCE` | `15` | Questions that may use the AI at the same time. The rest wait in line |
| `MAX_WAIT_SECONDS` | `120` | How long a question may wait in line before the user gets a "busy" message |
| `LLM_MAX_RETRIES` | `4` | Retries when OpenAI is busy or fails, with increasing pauses |
| `LLM_TIMEOUT_SECONDS` | `60` | Time limit for a single AI call |
| `MAX_RUNNING_PER_USER` | `2` | Questions one user may have running or waiting at once |
| `MAX_QUESTIONS_PER_MINUTE_PER_USER` | `5` | Questions one user may ask per minute |
| `FAKE_AI` | `0` | `1` replaces the AI with a 20-second fake answer, for load testing only |

**Choosing `MAX_AI_AT_ONCE`:** one question uses roughly 5,000–10,000 tokens. Compare
`MAX_AI_AT_ONCE × 3 questions per minute × tokens per question` with your OpenAI
tokens-per-minute limit (on the OpenAI platform under Settings → Limits), and keep a safety margin.

Users are identified by IP address. The waiting line and per-user counts are kept in memory,
so run **one** server process (in the cloud: one replica).

## API

| Method | Path | Description |
|---|---|---|
| `POST` | `/ask` | Body `{"question": "..."}` (1–1000 characters). Returns the answer and its evidence |
| `GET` | `/summary` | Spend totals with the SQL used to compute them |
| `GET` | `/health` | Returns `{"status": "ok"}` |
| `GET` | `/docs` | Interactive API documentation |

Example:

```bash
curl -X POST http://localhost:8000/ask \
  -H "Content-Type: application/json" \
  -d '{"question": "What are the top 5 vendors by spend?"}'
```

Response fields: `answer` (Markdown), `assumptions`, `policy_evidence` (cited sections quoted
from the policy), `data_evidence` (every SQL query with its columns and rows) and `warnings`.

| Status | Meaning |
|---|---|
| `400` | Not a real question (fewer than 3 letters or digits) |
| `422` | Missing, empty or too long question |
| `429` | The user is over a per-user limit |
| `503` | The app or OpenAI is too busy, or the OpenAI budget is used up |
| `502` / `504` | OpenAI could not be reached, or responded too slowly |

## How it works

### The agent

One LangChain agent (`create_agent`) with:

- **Model:** OpenAI `gpt-5` with `reasoning_effort="low"`.
- **System prompt:** the rules, a description of both tables generated from the data
  (columns, types, NULL counts and the allowed values of short lists such as vendor status),
  and the full procurement policy, which is short enough to include completely.
- **One tool, `execute_sql_query`:** runs one SQL query and returns up to 50 rows to the model.
  If a query fails, the error goes back to the model so it can fix the query and retry.
- **Structured output:** answer text, cited policy sections and assumptions.

A policy-only question usually needs one AI call; a data question needs two or more
(write SQL, then answer). Each question is answered independently, without memory of
earlier questions.

### Data safety

- `run_query` accepts exactly **one `SELECT` statement**. `DELETE`, `UPDATE`, `DROP`,
  multiple statements and so on are rejected before they run.
- After loading the CSVs, DuckDB is **locked**: no access to files or the internet, and no
  query can change that setting back.
- Every query has a **10-second time limit**, a 500 MB memory limit and 2 threads.
  Results are capped at 200 rows.
- The agent is limited to about 9 tool calls per question.

### Answer checks

- All arithmetic is done in SQL, not by the model. Amounts in different currencies are never
  added together, because the data has no exchange rates.
- **Number check:** every number in the answer must appear in a query result, the policy or
  the question. Otherwise the answer shows a warning.
- **Citation check:** cited sections must exist in the policy. The policy text shown to the
  user is quoted from the document by the server, not written by the model.
- Every question is written to the server log (who asked, the question, the SQL, the cited
  sections and any warnings).

## Testing

Run these from `backend/` with the virtual environment active.

| Command | What it checks | Calls OpenAI |
|---|---|---|
| `python database.py` | Prints how invalid and malicious queries are blocked (DELETE, DROP, file access…) | No |
| `python agent.py` | Number check and citation clean-up, then three full agent questions | Yes |
| `python eval.py` | 8 questions with known correct answers (5 numbers, 3 policy sections) | Yes |
| `python main.py` | Prints the summary and sends one question through `/ask` | Yes, unless `FAKE_AI=1` |

### Load test

`load_test.py` sends many questions at the same moment and reports how many were answered,
how many got a "busy" message and how long people waited. It uses the fake AI, so it costs nothing.

1. In `backend/.env`, set `FAKE_AI=1`, `MAX_RUNNING_PER_USER=1000` and
   `MAX_QUESTIONS_PER_MINUTE_PER_USER=1000`. All test requests come from one address, so the
   per-user limits must be raised.
2. Start the backend, then in a second terminal run `python load_test.py 200`.
3. Restore the settings afterwards.

## Deployment

The Docker image contains the backend, the built frontend and the data, and listens on port 8000.
To deploy it on a container platform:

- Build for the platform's processor type. Most cloud servers need
  `docker build --platform linux/amd64 -t finance-assistant .` (required when building on an Apple-chip Mac).
- Pass the settings from [Configuration](#configuration) as environment variables, with
  `OPENAI_API_KEY` stored as a secret.
- Run **one** replica (see Configuration).
- Use `/health` as the health check path.
- The image starts Uvicorn with `--forwarded-allow-ips "*"`, so the client IP is read from the
  platform's proxy headers. Only expose the container through the platform's ingress.

## Data

| File | Contents |
|---|---|
| `data/invoices_2025_clean.csv` | 140 invoices from 2025: number, date, vendor, description, amount (negative = credit note), currency (EUR, GBP, USD), cost center, purchase order number, approver |
| `data/vendor_master.csv` | 10 vendors: id, name, country, category, status (`ACTIVE`, `INACTIVE`, `ON_HOLD`) |
| `data/procurement_policy.md` | Procurement policy: purchase orders, approval thresholds, vendor management, currency and payment terms, credit notes, segregation of duties, audit and records, exceptions |

The data is loaded when the server starts. After changing a file, restart the server
(or rebuild the Docker image).
