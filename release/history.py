"""Read all reachable Git blobs and commit messages. Never print matching content."""
import re
import subprocess as sp
from collections import Counter

rules = {
    "private-key": rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----\s+[A-Za-z0-9+/]{48}",
    "token": rb"gh[pors]_[a-zA-Z0-9]{36}|github_pat_[\w]{60,}|AKIA[A-Z0-9]{16}|\b[0-9]{8,12}:[\w-]{35}\b",
    "database": rb"postgres(?:ql)?://[^/\s]+:[^/\s]+@",
    "account": rb"""(?i)\b(?:MUSIC_U|SESSDATA|sessionid|qm_keyst|qqmusic_key|CODA_ADMIN_KEY|CODA_SOURCE_KEY|concept_token)["']?\s*[:=]\s*["']?[a-z0-9._-]{20,}""",
}

def scan(data):
    return [name for name, pattern in rules.items() if re.search(pattern, data)]

if __name__ == "__main__":
    ids = sp.check_output(["git","rev-list","--all","--objects","--no-object-names"]).splitlines()
    counts = Counter()
    matches = 0
    for oid in ids:
        kind = sp.check_output(["git","cat-file","-t",oid]).strip()
        if kind not in (b"blob", b"commit", b"tag"):
            continue
        counts[kind] += 1
        for rule in scan(sp.check_output(["git","cat-file",kind,oid])):
            print("Review", rule, oid.decode())
            matches += 1
    print("Scanned", counts, "matches", matches)
    if matches or not counts[b"blob"] or not counts[b"commit"]:
        raise SystemExit(1)
