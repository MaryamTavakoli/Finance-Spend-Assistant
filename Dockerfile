# =====================================================================
# Kitchen 1: build the React page into finished files (needs Node.js)
# =====================================================================
FROM node:24-slim AS frontend
# FROM = start from a ready-made box that already has Node.js installed

WORKDIR /app/frontend
# WORKDIR = "go into this folder" (inside the box; created if missing)

COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci
# Copy only the package list first and install. Docker remembers each step, so if
# only your code changes (not the packages), this slow step is skipped next time.

COPY frontend/ ./
RUN npm run build
# Copy the React code and build it -> /app/frontend/dist

# =====================================================================
# Kitchen 2: the box that actually runs (needs Python)
# =====================================================================
FROM python:3.12-slim
WORKDIR /app
ENV PYTHONUNBUFFERED=1
# Print log lines immediately instead of saving them up, so Azure's log view is live.

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
# Same trick: install packages first, so code changes don't reinstall everything.

COPY backend/ backend/
COPY data/ data/
COPY --from=frontend /app/frontend/dist frontend/dist
# Same folder layout as on your laptop, so database.py finds ../data
# and main.py finds ../frontend/dist. Only the FINISHED page comes from kitchen 1.

RUN useradd --create-home appuser
USER appuser
# Safety: run as an ordinary user, not as the all-powerful "root" user.

WORKDIR /app/backend
EXPOSE 8000
# EXPOSE = a note saying "this app listens on port 8000"

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--forwarded-allow-ips", "*"]
# CMD = the command that runs when the box starts. Compared to your laptop:
#   no --reload             -> that's a development feature
#   --host 0.0.0.0          -> accept visitors from OUTSIDE the box (the default only accepts
#                              visitors from inside it, which would be nobody)
#   --forwarded-allow-ips * -> in the cloud, every visitor arrives through the cloud's front door.
#                              This tells uvicorn to read the REAL visitor's address from the
#                              note the front door attaches. Otherwise all users look like one
#                              person, and Step 6's per-user limit would block everyone.
#   ONE copy of the app     -> your waiting line and per-user counts live inside one copy 