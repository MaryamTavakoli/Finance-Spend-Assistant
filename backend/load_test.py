"""
load_test.py: pretend many people ask a question at the same moment, and measure
what they experience. Start the backend with FAKE_AI=1 first (no AI calls, no cost).

  python load_test.py 200
"""
import asyncio
import statistics
import sys
import time
from collections import Counter

import httpx

API = "http://localhost:8000"
N = int(sys.argv[1]) if len(sys.argv) > 1 else 200


async def one_person(client, i):
    """One person asks one question. Returns (status code, seconds waited)."""
    start = time.monotonic()
    r = await client.post(f"{API}/ask", json={"question": f"test question {i}"})
    return r.status_code, time.monotonic() - start


async def main():
    # max_connections=None: allow all N people at once (the default would stop at 100).
    limits = httpx.Limits(max_connections=None)
    async with httpx.AsyncClient(timeout=600, limits=limits) as client:
        people = [asyncio.create_task(one_person(client, i)) for i in range(N)]

        # While everyone is waiting: does the summary still load fast?
        await asyncio.sleep(5)
        t = time.monotonic()
        await client.get(f"{API}/summary")
        print(f"Summary while busy: {time.monotonic() - t:.2f} s")

        results = await asyncio.gather(*people)

    print(f"\n{N} people asked at the same time:")
    for code, count in sorted(Counter(c for c, _ in results).items()):
        meaning = {200: "answered", 503: "told 'very busy'", 429: "told 'too many questions'"}
        print(f"  {count:4d}  {meaning.get(code, f'other ({code})')}")

    waits = [s for c, s in results if c == 200]
    if waits:
        print(f"\nWaiting time for those answered: "
              f"shortest {min(waits):.0f} s, typical {statistics.median(waits):.0f} s, longest {max(waits):.0f} s")


asyncio.run(main())