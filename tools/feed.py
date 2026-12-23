#!/usr/bin/env python3
"""The mechanical half of a feed run, so that the scheduled Claude runs spend their tokens on judging papers.

    python3 -I tools/feed.py start   --type daily|weekly      what is new since the last run, already filtered
    python3 -I tools/feed.py show    DOI [DOI ...]            abstract, ids and author-stated limitations of a few papers
    python3 -I tools/feed.py publish --type ... --run FILE    merge, validate, build, log, commit and push in one step

`start` reads data.json from the "data" branch (tools/enumerate.py wrote it) and prints only the articles its rule kept
(tools/shortlist.py) that appeared, or got their abstract, after the last run of this type looked. `publish` takes one
JSON file (all keys optional):

    {"posts": [...],                                  new posts, newest first
     "edits": [{"id": "...", "set": {"takeHome": [...]}}],   corrections to existing posts
     "inboxDone": [{"line": "...", "headline": "..."}],      inbox.txt lines that were posted
     "pendingAdd": ["post id | PMC id | embargoed"], "pendingResolved": ["post id"],
     "notes": "markdown for the triage log: strongest candidates not posted, deferred items, connectors"}

It pushes to main, or, when main refuses, to claude/feed-<date>-<type>, which a workflow merges. It never forces a push.
Standard library only.
"""
import argparse
import datetime as dt
import json
import os
import subprocess
import sys
import tempfile
from zoneinfo import ZoneInfo

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)   # python3 -I leaves the script's folder out
import validate_posts  # noqa: E402
from shortlist import judge  # noqa: E402

ROOT = os.path.dirname(HERE)
SITE = "https://periopsignal.github.io/PeriopSignal/"
STATE = "log/last-run.json"
STALE_HOURS = 30
EDITABLE = {"headline", "summary", "takeHome", "authorLimitations", "authorBasis", "glance", "deepDive", "quiz", "url"}


def git(*args, check=True):
    r = subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True)
    if check and r.returncode:
        raise SystemExit(f"git {' '.join(args[:3])} failed:\n{(r.stderr or r.stdout).strip()[-1500:]}")
    return r


def path(p):
    return os.path.join(ROOT, p)


def load(p, default=None):
    try:
        with open(path(p), encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return default


def write(p, text):
    with open(path(p), "w", encoding="utf-8") as f:
        f.write(text)


def today():
    return dt.datetime.now(ZoneInfo("America/New_York")).date().isoformat()


def parse_time(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00"))


def data(args):
    """data.json, from --data or fetched from the data branch."""
    if args.data:
        with open(args.data, encoding="utf-8") as f:
            return json.load(f)
    git("fetch", "-q", "--depth=1", "origin", "data")
    return json.loads(git("show", "FETCH_HEAD:data.json").stdout)


def feed_dois(posts):
    out = set()
    for p in posts:
        for u in (p.get("url") or "", (p.get("citation") or {}).get("doi") or ""):
            u = u.lower()
            out.add(u.split("doi.org/", 1)[1] if "doi.org/" in u else u)
    return out - {""}


def since(state, kind):
    """The data the last run of this kind had read. A daily run also counts the Sunday sweep's reading."""
    seen = [state.get(k, {}).get("dataAt", "") for k in (("daily", "weekly") if kind == "daily" else ("weekly",))]
    return max(seen)


def candidates(d, posts, after):
    """The kept items new since `after`: first seen, or first with an abstract, later than that; the likeliest first."""
    have, out = feed_dois(posts), []
    for it in d["items"]:
        if it["doi"] in have:
            continue
        keep, why, score = (it["keep"], it["why"], it["score"]) if "keep" in it else judge(it)
        first = it.get("firstSeen") or it.get("created", "") + "T23:59:59Z"
        late = it.get("abstractSeen", "")
        if keep and (first > after or late > after):
            out.append({**it, "why": why, "score": score, "again": bool(after) and first <= after})
    return sorted(out, key=lambda i: (-i["score"], i["journal"], i["title"]))


SKIMMED = {"Core anesthesiology", "Cardiothoracic", "Echocardiography", "Regional, obstetric, pediatric"}


def left_out(d, posts, after):
    """The titles in the specialty's own journals that the rule did not keep, for the weekly run to skim: no rule finds everything (it keeps 95% of past posts)."""
    have = feed_dois(posts)
    return [it for it in d["items"] if it["group"] in SKIMMED and not it["noise"] and not it.get("bulk") and it["doi"] not in have
            and (it.get("firstSeen") or it["created"] + "T23:59:59Z") > after
            and not (it["keep"] if "keep" in it else judge(it)[0])]


def ending(abstract, n=260):
    """The end of an abstract, where the conclusion stands, from a sentence start when there is one."""
    if len(abstract) <= n:
        return abstract
    tail = abstract[-n:]
    cut = tail.find(". ")
    return tail[cut + 2:] if 0 <= cut < n // 2 else "…" + tail


def start(args):
    git("fetch", "-q", "origin", "main", check=False)
    d = data(args)
    posts = load("posts.json")["posts"]
    after = args.since or since(load(STATE, {}), args.type)
    age = (dt.datetime.now(dt.timezone.utc) - parse_time(d["generatedAt"])).total_seconds() / 3600
    found = candidates(d, posts, after)
    print(f"{args.type} run {today()} · data of {d['generatedAt']} ({age:.0f} h old) · last run read up to {after or 'nothing yet'}")
    if age > STALE_HOURS:
        print("STALE: the enumeration job has not published since. Say so in the notes; the next run picks up what is missing.")
    failed = [j["journal"] for j in d["journals"] if j["status"] != "ok"]
    if failed:
        print("Journals not reached: " + ", ".join(failed))
    print(f"\nPAPERS ({len(found)}, from {len(d['items'])} registered in {d['days']} days). DOI | journal | first author | why kept")
    for it in found:
        print(f"\n{it['title']}{' [abstract new]' if it['again'] else ''}\n  {it['doi']} | {it['journal']} | {it['firstAuthor']} | {it['why']}")
        if it["score"] >= 3:
            print("  " + (ending(it["abstract"]) or "(no abstract yet)"))
    if args.type == "weekly":
        rest = left_out(d, posts, after)
        print(f"\nLEFT OUT BY THE RULE ({len(rest)}), titles only: skim for anything it should have kept")
        for journal in dict.fromkeys(it["journal"] for it in rest):
            print(f"  {journal}: " + " | ".join(it["title"][:90] for it in rest if it["journal"] == journal))
    pages = [(k, x["line"]) for k, p in d["societyPages"].items() for x in p.get("recent", []) if x["seen"] > after]
    if pages:
        print(f"\nNEW LINES ON SOCIETY AND FDA PAGES ({len(pages)})")
        for k, line in pages:
            print(f"  {k}: {line[:220]}")
    down = [k for k, p in d["societyPages"].items() if p["status"] != 200]
    if down:
        print("Pages not reached: " + ", ".join(down))
    inbox = [l for l in open(path("inbox.txt"), encoding="utf-8").read().splitlines() if l.strip() and not l.startswith("#")]
    if inbox:
        print("\nINBOX (post these whatever the bar)\n  " + "\n  ".join(inbox))
    ready = {k: v for k, v in d.get("pmcPending", {}).items() if v["status"] == "full text"} if args.type == "weekly" else {}
    if ready:
        print("\nFULL TEXTS NOW OPEN (write authorLimitations, set authorBasis to full text, list the id in pendingResolved)")
        for k, v in ready.items():
            print(f"  {k}: {v['limitations'] or '(states no limitations)'}")
    if not (found or pages or inbox or ready):
        print("\nNOTHING NEW. Publish with an empty run file and stop.")


def show(args):
    items = {it["doi"]: it for it in data(args)["items"]}
    for doi in args.doi:
        it = items.get(doi.lower().split("doi.org/")[-1])
        if not it:
            print(f"{doi}: not in the enumeration data\n")
            continue
        print(f"{it['title']}\n{it['journal']} | {it['firstAuthor']} | published {it['published'] or '?'}, registered {it['created']}\n"
              f"https://doi.org/{it['doi']} | PMID {it['pmid'] or '-'} | {it['pmcid'] or 'no PMC id'} | open access: {it['oa']}\n"
              f"Abstract ({it['abstractSource'] or 'none'}): {it['abstract'] or '-'}\n"
              f"Limitations the authors state (full text): {it['limitations'] or '-'}\n")


def apply(run, posts_file):
    """The run's posts and edits put into the feed (in place). Returns the problems that stop it."""
    posts, problems = posts_file["posts"], []
    by_id = {p["id"]: p for p in posts}
    for e in run.get("edits", []):
        p, fields = by_id.get(e.get("id")), e.get("set") or {}
        if not p:
            problems.append(f"edit of {e.get('id')}: no such post")
        elif set(fields) - EDITABLE:
            problems.append(f"edit of {e['id']}: may not change {sorted(set(fields) - EDITABLE)}")
        else:
            p.update(fields)
    new, dois = [], feed_dois(posts)
    for p in run.get("posts", []):
        p = {**p, "addedAt": p.get("addedAt") or today()}
        p.pop("citation", None)   # a workflow fills it from Crossref
        if feed_dois([p]) & dois:
            problems.append(f"{p.get('id')}: already in the feed (same link or DOI)")
        new.append(p)
    posts_file["posts"] = new + posts
    return problems


def log_text(kind, d, run, after):
    counts = ", ".join(f"{j['journal']} {j['count']}" for j in d["journals"])
    failed = ", ".join(j["journal"] for j in d["journals"] if j["status"] != "ok") or "none"
    added = "\n".join(f"- {p['headline']} | {p['journal']} | {p['date']} | {p['url']}" for p in run.get("posts", [])) or "None."
    edits = "\n".join(f"- {e['id']}: {', '.join(e['set'])}" for e in run.get("edits", []))
    return (f"# {'Weekly sweep' if kind == 'weekly' else 'Daily triage'} {today()}\n\n"
            f"Data of {d['generatedAt']}, read from {after or 'the start of its window'} on.\n\n"
            f"## Posts added ({len(run.get('posts', []))})\n{added}\n\n"
            + (f"## Posts corrected ({len(run['edits'])})\n{edits}\n\n" if edits else "")
            + f"{(run.get('notes') or 'Nothing cleared the bar.').strip()}\n\n"
            f"## Articles registered per journal, last {d['days']} days\n{counts}\n\nJournals not reached: {failed}.\n")


def update_lines(run):
    """inbox.txt and log/pmc-pending.txt."""
    done = {x["line"].strip(): x["headline"] for x in run.get("inboxDone", [])}
    if done:
        lines = open(path("inbox.txt"), encoding="utf-8").read().splitlines()
        write("inbox.txt", "\n".join(f"# posted {today()}: {done[l.strip()]}" if l.strip() in done else l for l in lines) + "\n")
    add, gone = run.get("pendingAdd", []), set(run.get("pendingResolved", []))
    if add or gone:
        lines = open(path("log/pmc-pending.txt"), encoding="utf-8").read().splitlines()
        lines = [l for l in lines if l.startswith("#") or l.split("|")[0].strip() not in gone]
        write("log/pmc-pending.txt", "\n".join(lines + [l for l in add if l not in lines]) + "\n")


def prepare(args, run, d):
    """Every file of the run written on top of what is checked out, and committed."""
    state = load(STATE, {})
    after = since(state, args.type)
    if run.get("posts") or run.get("edits"):
        feed = load("posts.json")
        problems = apply(run, feed)
        if problems:
            raise SystemExit("Not published:\n" + "\n".join(problems))
        feed["generatedAt"] = dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as f:
            json.dump(feed, f, ensure_ascii=False, indent=1)
        problems = validate_posts.check(f.name)
        if problems:
            os.unlink(f.name)
            raise SystemExit("Not published, fix these in the run file:\n" + "\n".join(problems[:40]))
        write("posts.json", open(f.name, encoding="utf-8").read())
        os.unlink(f.name)
        b = subprocess.run([sys.executable, "-I", path("tools/build_site.py"), "--base-url", SITE, "--latest"], capture_output=True, text=True)
        if b.returncode:
            raise SystemExit("The site build failed:\n" + (b.stderr or b.stdout)[-1500:])
    update_lines(run)
    write(f"log/{today()}-{args.type}.md", log_text(args.type, d, run, after))
    state[args.type] = {"ran": today(), "dataAt": max(d["generatedAt"], state.get(args.type, {}).get("dataAt", ""))}
    write(STATE, json.dumps(state, indent=1) + "\n")
    git("add", "posts.json", "latest.json", "feed.xml", "index.html", "manifest.webmanifest", "inbox.txt", "log")
    n = len(run.get("posts", []))
    title = f"{'Weekly sweep' if args.type == 'weekly' else 'Daily update'} {today()} (+{n})"
    if run.get("edits"):
        title += f" + corrections ({len(run['edits'])})"
    c = git("commit", "-q", "-m", title, check=False)
    if c.returncode and "sign" in (c.stderr + c.stdout).lower():
        c = git("-c", "commit.gpgsign=false", "commit", "-q", "-m", title, check=False)
    if c.returncode:
        raise SystemExit("The commit failed:\n" + (c.stderr + c.stdout)[-1500:])
    return title


def publish(args):
    with open(args.run, encoding="utf-8") as f:
        run = json.load(f)
    d = data(args)
    if git("status", "--porcelain", "--untracked-files=no").stdout.strip():
        raise SystemExit("The checkout has changes of its own; start from a clean main.")
    start_at = git("rev-parse", "HEAD").stdout.strip()
    git("fetch", "-q", "origin", "main")
    if git("merge-base", "--is-ancestor", "HEAD", "origin/main", check=False).returncode:
        raise SystemExit("The checkout has commits that are not on main; start from a clean main.")
    error = ""
    for _ in range(3):
        # Always on top of the newest main: when another job pushed in between, the run is simply applied again.
        git("reset", "-q", "--hard", "origin/main")
        try:
            title = prepare(args, run, d)
        except SystemExit:
            git("reset", "-q", "--hard", start_at)
            raise
        if args.no_push:
            print(f"{title}: committed, not pushed")
            return
        p = git("push", "-q", "origin", "HEAD:refs/heads/main", check=False)
        if p.returncode == 0:
            print(f"{title}: pushed to main")
            return
        error = (p.stderr or p.stdout).strip()
        if not any(w in error for w in ("non-fast-forward", "fetch first", "cannot lock ref")):
            break
        git("fetch", "-q", "origin", "main")
    branch = f"claude/feed-{today()}-{args.type}"
    p = git("push", "-q", "origin", f"HEAD:refs/heads/{branch}", check=False)
    if p.returncode == 0:
        print(f"{title}: main refused the push, so it went to {branch} (merged by a workflow within minutes). Main said: {error[-300:]}")
        return
    raise SystemExit(f"NOT PUBLISHED: both pushes failed. The commit is in this checkout only.\nmain: {error[-600:]}\n{branch}: {(p.stderr or p.stdout).strip()[-600:]}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name, fn in (("start", start), ("show", show), ("publish", publish)):
        c = sub.add_parser(name)
        c.set_defaults(fn=fn)
        c.add_argument("--data", help="a data.json on disk instead of the data branch")
        if name != "show":
            c.add_argument("--type", choices=("daily", "weekly"), required=True)
        if name == "start":
            c.add_argument("--since", help="read from this ISO time on, whatever the last run read")
        if name == "show":
            c.add_argument("doi", nargs="+")
        if name == "publish":
            c.add_argument("--run", required=True)
            c.add_argument("--no-push", action="store_true")
    args = ap.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
