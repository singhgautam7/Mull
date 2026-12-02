"""Batch-rewrite ALL circular (Rule R3) definitions across the entire dictionary.

Covers:
  - Secondary / third / fourth senses of learning-set headwords
  - All circular senses (sense 1, sense 2, sense 3, ...) of lookup words

Uses large batches (default 200 words/request), batched retry accumulation,
and multi-key worker threads across GEMINI_API_KEY and BACKUP_GEMINI_API_KEY
to minimize total API requests and never exhaust daily quotas prematurely.

Results are appended immediately to tools/build_dictionary/work/non_circular_cache.jsonl
so runs are 100% resumable.
"""
from __future__ import annotations

import argparse
import collections
import datetime as dt
import json
import os
import queue
import random
import re
import sqlite3
import sys
import threading
import time
from pathlib import Path

_pkg_dir = str(Path(__file__).resolve().parent)
if _pkg_dir not in sys.path:
    sys.path.insert(0, _pkg_dir)

from llm_rewrite_v2 import (
    DailyQuotaExhaustedError,
    RateLimiter,
    Sustained429Error,
    load_env_file,
)
from qa_definitions import FUNCTION_WORDS, QAChecker, get_roots

DEFAULT_MODEL = "gemini-3.5-flash-lite"
FALLBACK_MODEL = "gemini-3.1-flash-lite"
DEFAULT_BATCH_SIZE = 200

SYSTEM_NON_CIRCULAR = """You rewrite circular English dictionary definitions so they are 100% NON-CIRCULAR while preserving the exact sense meaning.

Strict Rules:
1. NEVER use the headword, any word in `forbidden`, or any word sharing the same root/stem (e.g. for "frazzle" never use "frazzled", "frazzling"; for "abhorrence" never use "abhor", "abhorrent", "abhorring"; for "acetosity" never use "acetous").
2. NEVER use circular patterns such as "in a ___ manner/way", "the quality/state/condition of being ___", "the act/process of ___ing", or "relating/pertaining to ___" where ___ shares a root with the headword.
3. Preserve the exact sense meaning of `current_def`. Do NOT substitute a different sense of the word.
4. If `current_def` starts with a parenthetical register/domain/dialect label like "(informal)", "(obsolete)", "(historical)", "(archaic)", "(anatomy)", etc., preserve that leading label at the start of `definition_full`.
5. Keep `definition_short` concise (at most 14 words, plain clear UK English, single sentence, no semicolons or em dashes).
6. Keep `definition_full` clear and concise (at most 25 words, natural UK English such as colour, behaviour, fibre, organise where appropriate).
7. Return one object for EVERY `word_key` in the input array."""

SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "items": {
            "type": "ARRAY",
            "items": {
                "type": "OBJECT",
                "properties": {
                    "word_key": {"type": "STRING"},
                    "definition_short": {"type": "STRING"},
                    "definition_full": {"type": "STRING"},
                },
                "required": ["word_key", "definition_short", "definition_full"],
            },
        }
    },
    "required": ["items"],
}


def is_genuine_r3_flag(detail: str, headword: str) -> bool:
    """Return True if an R3 flag represents genuine circularity (not rank-only or article false positive)."""
    if "is harder than headword" in detail:
        return False
    hl = headword.lower().strip()
    if hl in FUNCTION_WORDS and (
        "contains the headword" in detail or "contains family word" in detail
    ):
        return False
    return True


def check_entry_non_circular(
    short_def: str,
    full_def: str,
    headword: str,
    word_key: str,
    hw_rank: int,
    checker: QAChecker,
) -> tuple[bool, list[str]]:
    """Validate rewritten short_def + full_def for zero genuine R3 circularity and basic shape."""
    reasons: list[str] = []
    s = (short_def or "").strip()
    f = (full_def or "").strip()
    if not s or not f:
        return False, ["empty definition_short or definition_full"]
    if ";" in s or "\u2014" in s or "--" in s:
        reasons.append("definition_short contains semicolon or em-dash")
    if len(s.split()) > 16:
        reasons.append(f"definition_short too long ({len(s.split())} words)")
    if len(f.split()) > 32:
        reasons.append(f"definition_full too long ({len(f.split())} words)")

    family = checker.get_family_words(headword, word_key)
    r3_fails = checker.check_r3_circular(s, f, headword, family, hw_rank or 999999)
    genuine_r3 = [d for d in r3_fails if is_genuine_r3_flag(d, headword)]
    reasons.extend(genuine_r3)
    return len(reasons) == 0, reasons


def load_cached_passing(cache_path: Path) -> tuple[dict[str, dict], dict[str, list[str]]]:
    """Load latest qa_passed=True entries and latest failed reasons from non_circular_cache.jsonl."""
    passed: dict[str, dict] = {}
    failed_words: dict[str, list[str]] = collections.defaultdict(list)
    if not cache_path.is_file():
        return passed, failed_words
    for line in cache_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            rec = json.loads(line)
        except Exception:
            continue
        wk = rec.get("word_key")
        if not wk:
            continue
        if rec.get("qa_passed") and rec.get("output"):
            passed[wk] = rec
        elif rec.get("qa_reasons"):
            caught = re.findall(r"'([^']+)'", " ".join(rec["qa_reasons"]))
            for cw in caught:
                cwl = cw.lower().strip()
                if cwl and " " not in cwl and cwl not in failed_words[wk]:
                    failed_words[wk].append(cwl)
    return passed, failed_words


def find_circular_candidates(
    db_path: Path,
    checker: QAChecker,
    cached: dict[str, dict],
    max_tier: int = 4,
    min_tier: int = 0,
    prev_failed_words: dict[str, list[str]] | None = None,
) -> list[dict]:
    """Find all rows with genuine R3 circularity not yet resolved in cache, ordered by tier."""
    con = sqlite3.connect(db_path)
    learning_hns = {
        r[0] for r in con.execute("SELECT DISTINCT headword_norm FROM words WHERE in_learning_set = 1")
    }
    rows = con.execute(
        """SELECT id, word_key, headword, headword_norm, pos, sense_index,
                  definition_short, definition_full, freq_rank, in_learning_set, band
           FROM words"""
    ).fetchall()
    con.close()

    candidates: list[tuple[int, int, int, str, dict]] = []
    for r in rows:
        id_val, wk, hw, hn, pos, sidx, dshort, dfull, frank, in_l, band = r
        # Skip if already resolved in cache AND still passes non-circularity check
        c_rec = cached.get(wk)
        if c_rec:
            co = c_rec["output"]
            ok, _ = check_entry_non_circular(
                co.get("definition_short", ""),
                co.get("definition_full", ""),
                hw,
                wk,
                frank or 999999,
                checker,
            )
            if ok:
                continue

        short_use = dshort if dshort else dfull
        family = checker.get_family_words(hw, wk)
        r3_flags = checker.check_r3_circular(short_use, dfull or "", hw, family, frank or 999999)
        genuine = [d for d in r3_flags if is_genuine_r3_flag(d, hw)]
        if not genuine:
            continue

        if in_l == 1 or hn in learning_hns:
            tier = 0
        elif band in ("core", "everyday", "well_read") and sidx > 1:
            tier = 1
        elif band in ("core", "everyday", "well_read"):
            tier = 2
        elif sidx > 1:
            tier = 3
        else:
            tier = 4

        if tier < min_tier or tier > max_tier:
            continue

        # Precompute compact forbidden list for the LLM prompt
        hw_roots = {rt for rt in get_roots(hw.lower()) if len(rt) >= 4}
        extra_failed = (prev_failed_words or {}).get(wk, [])
        forbidden_set = {hw.lower()} | hw_roots | set(extra_failed) | {
            f for f in family if len(f) >= 3 and " " not in f
        }
        forbidden = sorted(forbidden_set, key=lambda x: (x not in extra_failed, len(x), x))[:60]

        entry = {
            "word_key": wk,
            "headword": hw,
            "pos": pos,
            "sense_index": sidx,
            "band": band,
            "tier": tier,
            "freq_rank": frank or 999999,
            "current_def": dfull or "",
            "current_short": dshort or "",
            "forbidden": forbidden,
            "reasons": genuine,
        }
        candidates.append((tier, frank or 999999, sidx, wk, entry))

    candidates.sort(key=lambda x: (x[0], x[1], x[2], x[3]))
    return [x[4] for x in candidates]


def request_batch(
    client,
    model: str,
    payload: list[dict],
    rate_limiter: RateLimiter,
    fallback_model: str | None = None,
) -> list[dict]:
    """Call Gemini API for a batch with backoff on transient errors."""
    from google.genai import types

    contents = json.dumps(payload, ensure_ascii=False)
    cur_model = model
    max_retries = 5

    for attempt in range(max_retries + 1):
        rate_limiter.acquire()
        try:
            config = types.GenerateContentConfig(
                system_instruction=SYSTEM_NON_CIRCULAR,
                response_mime_type="application/json",
                response_schema=SCHEMA,
                max_output_tokens=32768,
            )
            response = client.models.generate_content(
                model=cur_model,
                contents=contents,
                config=config,
            )
            text = getattr(response, "text", "") or ""
            data = json.loads(text)
            items = data.get("items", [])
            wanted = {it["word_key"] for it in payload}
            return [it for it in items if isinstance(it, dict) and it.get("word_key") in wanted]
        except Exception as e:
            msg = str(e)
            code = getattr(e, "code", None) or getattr(e, "status_code", None)
            is_429 = code == 429 or "RESOURCE_EXHAUSTED" in msg or "429" in msg or "quota" in msg.lower()
            is_transient = (
                code in (500, 502, 503, 504)
                or "UNAVAILABLE" in msg
                or "DEADLINE_EXCEEDED" in msg
                or "high demand" in msg.lower()
                or "try again later" in msg.lower()
                or "json" in msg.lower()
            )
            if "per day" in msg.lower() or "daily" in msg.lower():
                if fallback_model and cur_model != fallback_model:
                    print(f"  [MODEL FALLBACK] {cur_model} hit daily quota -> switching to {fallback_model}", flush=True)
                    cur_model = fallback_model
                    continue
                raise DailyQuotaExhaustedError(f"Daily quota exhausted on {cur_model}: {msg}")

            if is_429 or is_transient:
                if attempt >= max_retries:
                    if is_429:
                        raise Sustained429Error(f"Sustained 429 on {cur_model}: {msg}")
                    raise
                sleep_s = min(60.0, (2.0 ** (attempt + 1))) + random.uniform(0.5, 2.0)
                print(f"  [retry {attempt+1}/{max_retries} on {cur_model}] {type(e).__name__}: sleeping {sleep_s:.1f}s...", flush=True)
                time.sleep(sleep_s)
                continue
            raise
    return []


def run_batches_with_keys(
    entries: list[dict],
    checker: QAChecker,
    cache_path: Path,
    model: str,
    batch_size: int,
    rpm: int,
    rpd: int,
    max_rounds: int = 3,
    single_key: bool = False,
) -> tuple[int, int]:
    """Process all entries across available API keys using batched retries."""
    from google import genai
    from google.genai import types

    load_env_file()
    keys = []
    for kn in ("GEMINI_API_KEY", "BACKUP_GEMINI_API_KEY"):
        v = os.environ.get(kn)
        if v and v not in keys:
            keys.append(v)
    if not keys:
        raise ValueError("No GEMINI_API_KEY found in environment or .env")
    if single_key:
        keys = keys[:1]

    print(f"Configured {len(keys)} Gemini API key(s), batch_size={batch_size}, rpm={rpm}/key, model={model}")

    cache_lock = threading.Lock()
    stats_lock = threading.Lock()
    stats = {"passed": 0, "failed": 0, "requests": 0}
    total_start = time.time()

    cache_path.parent.mkdir(parents=True, exist_ok=True)
    out_f = open(cache_path, "a", encoding="utf-8")

    pending = list(entries)
    for round_no in range(1, max_rounds + 1):
        if not pending:
            break
        cur_bs = batch_size if round_no == 1 else min(batch_size, 80)
        batches = [pending[i : i + cur_bs] for i in range(0, len(pending), cur_bs)]
        print(f"\n=== Round {round_no}/{max_rounds}: {len(pending):,} entries across {len(batches):,} batches (batch_size={cur_bs}) ===", flush=True)

        q: queue.Queue[tuple[int, list[dict]]] = queue.Queue()
        for idx, b in enumerate(batches, 1):
            q.put((idx, b))

        next_round_pending: list[dict] = []
        round_stop = threading.Event()

        def worker(key_idx: int, api_key: str) -> None:
            client = genai.Client(api_key=api_key, http_options=types.HttpOptions(timeout=90000))
            limiter = RateLimiter(rpm=rpm, rpd=rpd)
            while not round_stop.is_set():
                try:
                    b_idx, batch = q.get_nowait()
                except queue.Empty:
                    return

                payload = [
                    {
                        "word_key": it["word_key"],
                        "headword": it["headword"],
                        "pos": it["pos"],
                        "current_def": it["current_def"],
                        "forbidden": it["forbidden"],
                        **({"previous_rejected": it["prev_out"], "rejected_reasons": it["prev_reasons"]} if "prev_out" in it else {}),
                    }
                    for it in batch
                ]

                try:
                    outputs = request_batch(client, model, payload, limiter, fallback_model=FALLBACK_MODEL)
                    with stats_lock:
                        stats["requests"] += 1
                except (DailyQuotaExhaustedError, Sustained429Error) as e:
                    print(f"  [KEY {key_idx+1} STOPPED] {e}", flush=True)
                    # Put batch back only if another worker might still be running? Or record to next_round_pending
                    with stats_lock:
                        next_round_pending.extend(batch)
                    q.task_done()
                    return
                except Exception as e:
                    print(f"  [KEY {key_idx+1} BATCH {b_idx} ERR] {e}", flush=True)
                    with stats_lock:
                        next_round_pending.extend(batch)
                    q.task_done()
                    continue

                out_map = {o["word_key"]: o for o in outputs}
                recs_to_write = []
                batch_pass = 0
                batch_fail_items = []
                ts = dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")

                for it in batch:
                    wk = it["word_key"]
                    out = out_map.get(wk)
                    if not out:
                        it["prev_out"] = None
                        it["prev_reasons"] = ["missing from response"]
                        batch_fail_items.append(it)
                        continue
                    ok, reasons = check_entry_non_circular(
                        out.get("definition_short", ""),
                        out.get("definition_full", ""),
                        it["headword"],
                        wk,
                        it["freq_rank"],
                        checker,
                    )
                    rec = {
                        "word_key": wk,
                        "rules_version": "non_circular_v3",
                        "model": model,
                        "generated_at": ts,
                        "attempt": round_no,
                        "qa_passed": ok,
                        "qa_reasons": reasons,
                        "output": out if ok else None,
                    }
                    recs_to_write.append(json.dumps(rec, ensure_ascii=False))
                    if ok:
                        batch_pass += 1
                    else:
                        it["prev_out"] = out
                        it["prev_reasons"] = reasons
                        caught_words = re.findall(r"'([^']+)'", " ".join(reasons))
                        for cw in caught_words:
                            cwl = cw.lower().strip()
                            if cwl and " " not in cwl and cwl not in it["forbidden"]:
                                it["forbidden"].append(cwl)
                        batch_fail_items.append(it)

                with cache_lock:
                    if recs_to_write:
                        out_f.write("\n".join(recs_to_write) + "\n")
                        out_f.flush()

                with stats_lock:
                    stats["passed"] += batch_pass
                    if round_no == max_rounds:
                        stats["failed"] += len(batch_fail_items)
                    else:
                        next_round_pending.extend(batch_fail_items)
                    elapsed = time.time() - total_start
                    rate = (stats["passed"] / elapsed * 60.0) if elapsed > 0 else 0.0
                    print(
                        f"  [key {key_idx+1} | r{round_no} batch {b_idx}/{len(batches)}] "
                        f"+{batch_pass}/{len(batch)} ok | total_ok={stats['passed']:,} "
                        f"reqs={stats['requests']} | {rate:.0f} w/min",
                        flush=True,
                    )
                q.task_done()

        threads = [
            threading.Thread(target=worker, args=(idx, k), daemon=True)
            for idx, k in enumerate(keys)
        ]
        for t in threads:
            t.start()
        for t in threads:
            t.join()

        pending = next_round_pending

    out_f.close()
    return stats["passed"], len(pending)


def main() -> int:
    parser = argparse.ArgumentParser(description="Fix all circular R3 definitions across Mull dictionary.")
    parser.add_argument("--db", type=Path, default=Path("tools/build_dictionary/work/dictionary.db"))
    parser.add_argument("--wordnet", type=Path, default=Path("tools/build_dictionary/raw/english-wordnet-2024.xml.gz"))
    parser.add_argument("--cache", type=Path, default=Path("tools/build_dictionary/work/non_circular_cache.jsonl"))
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--batch-size", type=int, default=DEFAULT_BATCH_SIZE)
    parser.add_argument("--min-tier", type=int, default=0)
    parser.add_argument("--max-tier", type=int, default=4, help="0=learning sec, 1=core/everyday/well_read s>1, 2=core/everyday/well_read s=1, 3=uncommon s>1, 4=all")
    parser.add_argument("--limit", type=int, default=None)
    parser.add_argument("--rpm", type=int, default=20)
    parser.add_argument("--rpd", type=int, default=1400)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--single-key", action="store_true")
    args = parser.parse_args()

    wn = args.wordnet if args.wordnet.is_file() else None
    checker = QAChecker(args.db, wordnet_path=wn)
    cached, prev_failed_words = load_cached_passing(args.cache)
    print(f"Loaded {len(cached):,} valid entries from {args.cache}")

    candidates = find_circular_candidates(
        args.db,
        checker,
        cached,
        max_tier=args.max_tier,
        min_tier=args.min_tier,
        prev_failed_words=prev_failed_words,
    )
    by_tier = collections.Counter(c["tier"] for c in candidates)
    print(f"Found {len(candidates):,} remaining genuine R3 circular entries:")
    tier_names = {
        0: "Tier 0 (learning-set secondary senses / POS)",
        1: "Tier 1 (core/everyday/well_read sense > 1, incl. frazzle)",
        2: "Tier 2 (core/everyday/well_read sense == 1)",
        3: "Tier 3 (uncommon sense > 1)",
        4: "Tier 4 (uncommon sense == 1)",
    }
    for t in sorted(by_tier):
        print(f"  {tier_names.get(t, t)}: {by_tier[t]:,}")
    print(f"Estimated requests at batch_size={args.batch_size}: ~{(len(candidates) + args.batch_size - 1) // args.batch_size:,}")

    if args.limit:
        candidates = candidates[: args.limit]
        print(f"Limiting to first {len(candidates):,} candidates.")

    if args.dry_run or not candidates:
        return 0

    passed, remaining = run_batches_with_keys(
        candidates,
        checker=checker,
        cache_path=args.cache,
        model=args.model,
        batch_size=args.batch_size,
        rpm=args.rpm,
        rpd=args.rpd,
        single_key=args.single_key,
    )
    print(f"\nDone: {passed:,} rewritten & QA-passed, {remaining:,} remaining.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
