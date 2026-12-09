#!/usr/bin/env python3
"""Refuse a dry-run SQL file that could end the runner's transaction or reach outside the copy database.

  sql-guard.py <file.sql>   → exit 0 = allowed; exit 1 = refused, one reason per line on stdout

This is the SECOND line of defence. The first: the file runs against ssmpd_dryrun (a nightly copy of the database,
outbound calls neutralised, no secrets) as dryrun_runner, a role with no superuser / createrole / server-file /
server-program rights, inside BEGIN … ROLLBACK with time limits and a watchdog. A refused file is reported, never run.

Accepted shape = the repo's tests/*-live-rollback.sql: «begin;» anywhere (harmless, the runner's transaction is
already open), «rollback;» only as the LAST statement (the runner adds its own), plain SQL and DO blocks.
"""
import re, sys

MAX_BYTES = 200_000
# psql meta-commands that only change the display. Everything else is refused: \i/\o/\! touch files or the shell, and
# \set / \gset / \gexec could build a top-level COMMIT this check cannot see (e.g. \set x commit then :x;).
SAFE_META = {"echo", "qecho", "warn", "timing", "x", "t", "a"}   # (\\pset could turn a pager program on)
# first word of a top-level statement that controls the transaction
# (BEGIN / START TRANSACTION are harmless: the runner's transaction is already open, PostgreSQL only warns)
TX_WORDS = {"commit", "end", "abort", "rollback", "prepare"}
# anywhere in the file, function bodies included (after comments and string literals are removed)
RULES = [
    (r"\bcopy\s+(\(|[\w.\"]+\s*(\([^)]*\)\s*)?(from|to)\b)", "COPY (server files / programs)"),
    (r"\bdblink\w*\s*\(|\bpostgres_fdw\b|\bforeign\s+(data\s+wrapper|table|server)\b|\bimport\s+foreign\b|\buser\s+mapping\b", "connections outside the database"),
    (r"\bnet\s*\.\s*http_\w+\s*\(|\bhttp_(get|post|put|delete|patch|head|request)\s*\(", "outbound HTTP"),
    (r"\balter\s+system\b|\bpg_reload_conf\b|\bpg_(terminate|cancel)_backend\b|\bpg_(read|read_binary|stat)_file\b|\bpg_ls_\w+\s*\(|\blo_(import|export)\b", "server administration / server files"),
    (r"\b(create|drop|alter)\s+(database|role|user|group|tablespace|extension|subscription|publication|server)\b", "database / role / extension / server change"),
    # lock_timeout may be set (tests use «set local lock_timeout = '5s'»); the statement time limit may not (the
    # watchdog would still stop it, but a clear refusal is better)
    (r"\bset\s+(session\s+|local\s+)?(statement_timeout|idle_in_transaction_session_timeout|transaction_timeout)\b|\bset\s+session\s+characteristics\b|\breset\s+(all|statement_timeout)\b|\bset_config\s*\(\s*'?\s*(statement_timeout|idle_in_transaction_session_timeout|transaction_timeout)", "changes the runner's statement time limit"),
    (r"\bsession_authorization\b", "SESSION AUTHORIZATION"),
    (r"\bvacuum\b|\bcluster\s+\w|\breindex\b|\bcheckpoint\b|^\s*load\s", "maintenance commands"),
]

def strip_comments(sql):
    sql = re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)
    return re.sub(r"--[^\n]*", " ", sql)

def strip_strings(sql):
    return re.sub(r"[eE]?'(?:[^'\\]|''|\\.)*'", "''", sql, flags=re.S)

def strip_dollar_bodies(sql):
    return re.sub(r"(\$[A-Za-z_]*\$).*?\1", " $body$ ", sql, flags=re.S)

def check(raw):
    if len(raw) > MAX_BYTES: return ["file larger than %d bytes" % MAX_BYTES]
    try: sql = raw.decode("utf-8")
    except UnicodeDecodeError: return ["not UTF-8 text"]
    if "\x00" in sql: return ["NUL byte"]
    reasons = []
    body = strip_strings(strip_comments(sql))
    top = strip_dollar_bodies(body)
    # a psql meta-command can start anywhere outside quotes (e.g. «select … \\gexec»), not only at a line start
    for m in re.finditer(r"\\(\w*)", top):
        if m.group(1).lower() not in SAFE_META:
            reasons.append("psql meta-command \\%s (only display commands like \\echo \\x \\timing are allowed)" % m.group(1)); break
    # top-level statements (meta-commands removed): no COMMIT / END / ABORT / PREPARE TRANSACTION; «rollback» only last
    stmts = [s.strip() for s in re.sub(r"\\\w*[^\n]*", " ", top).split(";") if s.strip()]
    for i, s in enumerate(stmts):
        w = re.match(r"(\w+)", s)
        w = w.group(1).lower() if w else ""
        if w not in TX_WORDS: continue
        if w == "prepare" and not re.match(r"prepare\s+transaction\b", s, re.I): continue   # PREPARE name AS … is fine
        if w == "rollback" and i == len(stmts) - 1 and s.lower() == "rollback": continue
        reasons.append("top-level %s (statement %d): only «rollback;» as the last statement is allowed — nothing may run after a rollback (it would commit)" % (w.upper(), i + 1))
    reasons += [why for pat, why in RULES if re.search(pat, body, re.I | re.M)]
    if not stmts: reasons.append("no SQL statement")
    return reasons

if __name__ == "__main__":
    reasons = check(open(sys.argv[1], "rb").read())
    for r in reasons: print(r)
    sys.exit(1 if reasons else 0)
