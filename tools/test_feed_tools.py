#!/usr/bin/env python3
"""Tests of the feed job's tools: the shortlist rule, the enumeration's time budget and memory, and feed.py's publish.

    python3 -I tools/test_feed_tools.py

No network: services are stand-ins, and publishing goes to a repository in a temporary folder.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import enumerate as en  # noqa: E402  (tools/enumerate.py, not the builtin)
import feed  # noqa: E402
from shortlist import judge  # noqa: E402

ROOT = os.path.dirname(HERE)
NOW = "2026-12-23T07:00:00Z"


def item(doi="10.1/a", title="Ketamine for delirium: a randomized trial", journal="Anesthesiology", group="Core anesthesiology", **k):
    return {"doi": doi, "title": title, "journal": journal, "group": group, "created": "2026-12-22", "published": "2026-12-22",
            "firstAuthor": "Doe", "noise": False, "abstract": "", "abstractSource": "", "pmid": "", "pmcid": "", "oa": None,
            "oaUrl": "", "limitations": "", "bulk": False, **k}


class Shortlist(unittest.TestCase):
    def test_papers_already_posted_are_kept(self):
        posts = [p for p in feed.load("posts.json")["posts"] if (p.get("citation") or {}).get("doi") and p.get("title")]
        missed = [p["title"] for p in posts
                  if not judge(item(title=p["title"], journal=p["journal"], group="", abstract=p["summary"]))[0]]
        self.assertGreater(len(posts), 100)
        self.assertLess(len(missed) / len(posts), 0.08, missed)

    def test_kept(self):
        for title, journal, group in [
            ("Tricuspid-Valve Intervention in Heart Failure", "NEJM", "General medicine and surgery"),
            ("An American College of Chest Physicians Clinical Practice Guideline on Bleeding", "Chest", "Thoracic and liver"),
            ("The STS Intermacs 2025 Annual Report", "Annals of Thoracic Surgery", "Cardiothoracic"),
        ]:
            self.assertTrue(judge(item(title=title, journal=journal, group=group))[0], title)

    def test_left_out(self):
        for k in [dict(title="Reply to: Ketamine for delirium: a randomized trial"), dict(title="Consensus on fluids. Comment on Br J Anaesth 2026"),
                  dict(title="Ketamine for delirium: protocol for a randomized trial"), dict(title="Propofol in rats: a randomized study"),
                  dict(noise=True), dict(bulk=True), dict(title="A randomized trial of an eczema cream", journal="JAMA", group="General medicine and surgery")]:
            self.assertFalse(judge(item(**k))[0], k)


class Enumeration(unittest.TestCase):
    def setUp(self):
        self.get, self.budget, self.sleep = en.get, en.BUDGET, en.time.sleep
        en.BUDGET, en.time.sleep = en.Budget(), lambda s: None

    def tearDown(self):
        en.get, en.BUDGET, en.time.sleep = self.get, self.budget, self.sleep

    def test_a_service_that_refuses_is_left_alone(self):
        calls = []
        en.get = lambda url, **k: calls.append(url) or (429, b"")
        en.openalex_enrich([item(doi=f"10.1/{i}") for i in range(1000)])
        self.assertEqual(len(calls), 3, "20 chunks, but no more than three refusals")
        self.assertIn("OpenAlex: 17 calls skipped (refusing)", en.BUDGET.notes())

    def test_nothing_is_started_once_time_is_up(self):
        en.BUDGET = en.Budget(0)
        en.get = lambda url, **k: self.fail("asked after the budget")
        self.assertEqual(en.openalex_enrich([item()]), 0)
        self.assertEqual(en.bioc_limitations("PMC1")[0], "error: skipped")

    def test_a_slow_crossref_leaves_time_for_the_lookups(self):
        en.BUDGET = en.Budget(0)
        en.BUDGET.reserve(8)
        self.assertTrue(en.BUDGET.allows("OpenAlex"))
        left = en.Budget(22)
        end = left.end
        left.reserve(8)
        self.assertEqual(left.end, end, "never shortened")

    def test_what_was_known_is_kept_and_not_asked_for_again(self):
        old = item(abstract="Known.", pmcid="PMC1", limitations="Small.", fullText=True, firstSeen="2026-12-20T07:00:00Z", abstractSeen="2026-12-21T07:00:00Z")
        items = [item(), item(doi="10.1/new"), item(doi="10.1/bare")]
        self.assertEqual(en.reuse(items, {"items": [old, item(doi="10.1/bare", created="2026-12-22")]}, NOW), 2)
        self.assertEqual((items[0]["abstract"], items[0]["limitations"], items[0]["firstSeen"]), ("Known.", "Small.", "2026-12-20T07:00:00Z"))
        self.assertEqual(items[1]["firstSeen"], NOW)
        self.assertEqual([i["doi"] for i in en.wanted(items, "2026-12-15")], ["10.1/new", "10.1/bare"], "new, or recent without an abstract")
        self.assertEqual([i["doi"] for i in en.wanted(items, "2026-12-23")], ["10.1/new"])

    def test_a_bulk_registration_is_not_looked_up(self):
        items = [item(doi=f"10.1/{i}", journal="Chest") for i in range(4800)] + [item(doi="10.1/x")]
        self.assertEqual(en.mark_bulk(items), 4800)
        self.assertEqual([i["doi"] for i in en.wanted(items, "")], ["10.1/x"])

    def run_main(self, previous, answer, budget="22"):
        en.get = answer
        journals, pages = en.JOURNALS, en.SOCIETY_PAGES
        post = en.post_json
        en.JOURNALS, en.SOCIETY_PAGES = [("Core anesthesiology", "Anesthesiology", ["1"])], {"asa": "https://asa.example/"}
        en.post_json = lambda *a, **k: (429, b"")
        with tempfile.TemporaryDirectory() as t:
            prev, out = os.path.join(t, "p.json"), os.path.join(t, "o.json")
            json.dump(previous, open(prev, "w"))
            argv, sys.argv = sys.argv, ["enumerate.py", "--out", out, "--previous", prev, "--budget", budget, "--lookups", budget]
            try:
                en.main()
                return json.load(open(out))
            finally:
                sys.argv = argv
                en.JOURNALS, en.SOCIETY_PAGES, en.post_json = journals, pages, post

    def test_a_run_out_of_time_still_publishes(self):
        today = en.dt.date.today().isoformat()

        def answer(url, **k):
            self.assertNotIn("crossref", url, "asked after the budget")
            return 200, b"<p>A new practice guideline is out today</p>"
        previous = {"generatedAt": NOW, "items": [item(created=today)], "societyPages": {"asa": {"text": "An older line of the page"}}}
        d = self.run_main(previous, answer, "0")
        self.assertEqual([(i["doi"], i["keep"]) for i in d["items"]], [("10.1/a", True)])
        self.assertEqual([x["line"] for x in d["societyPages"]["asa"]["recent"]], ["A new practice guideline is out today"])

    def test_a_new_article_is_judged_and_stamped(self):
        today = en.dt.date.today()

        def answer(url, **k):
            if "crossref" in url:
                created = {"date-parts": [[today.year, today.month, today.day]]}
                return 200, json.dumps({"message": {"items": [{"DOI": "10.1/A", "title": ["Ketamine: a randomized trial"], "created": created}],
                                                    "total-results": 1}}).encode()
            return 503, b""
        it = self.run_main({}, answer)["items"][0]
        self.assertEqual((it["doi"], it["keep"], it["why"], it["abstractSeen"]), ("10.1/a", True, "trial", ""))
        self.assertTrue(it["firstSeen"].startswith(str(today.year)))

    def test_a_journal_that_fails_keeps_yesterdays_articles_and_page_lines_last(self):
        today = en.dt.date.today().isoformat()
        previous = {"generatedAt": NOW, "items": [item(created=today)],
                    "societyPages": {"asa": {"text": "The page as it was yesterday", "recent": [{"line": "New advisory", "seen": today + "T01:00:00Z"}]}}}
        d = self.run_main(previous, lambda url, **k: (503, b""))
        self.assertEqual([i["doi"] for i in d["items"]], ["10.1/a"])
        self.assertEqual(d["journals"][0]["status"], "failed")
        self.assertEqual(d["societyPages"]["asa"]["recent"][0]["line"], "New advisory")
        self.assertEqual(d["societyPages"]["asa"]["text"], "The page as it was yesterday")


class Publish(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.remote, self.clone = os.path.join(self.tmp, "remote.git"), os.path.join(self.tmp, "clone")
        os.makedirs(self.clone)
        for d in ("tools", "src"):
            shutil.copytree(os.path.join(ROOT, d), os.path.join(self.clone, d), ignore=shutil.ignore_patterns("__pycache__"))
        os.makedirs(os.path.join(self.clone, "log"))
        for f in (".gitignore", "posts.json", "reference.json", "latest.json", "feed.xml", "index.html", "manifest.webmanifest", "log/pmc-pending.txt"):
            shutil.copy(os.path.join(ROOT, f), os.path.join(self.clone, f))
        self.put("inbox.txt", "# Inbox\n10.1/wanted\n")
        self.sh("git", "init", "-q", "--bare", "-b", "main", self.remote)
        self.sh("git", "init", "-q", "-b", "main")
        self.setup_git(self.clone)
        self.sh("git", "remote", "add", "origin", self.remote)
        self.sh("git", "add", "-A"); self.sh("git", "commit", "-q", "-m", "start"); self.sh("git", "push", "-q", "origin", "main")
        self.data = os.path.join(self.tmp, "data.json")
        json.dump({"generatedAt": NOW, "days": 21, "journals": [{"journal": "Anesthesiology", "count": 2, "status": "ok"}],
                   "items": [item(abstract="Found. It worked.", firstSeen=NOW, abstractSeen=NOW)],
                   "societyPages": {}, "pmcPending": {}}, open(self.data, "w"))

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def setup_git(self, where):
        for k, v in (("user.name", "t"), ("user.email", "t@example.invalid"), ("commit.gpgsign", "false")):
            self.sh("git", "config", k, v, cwd=where)

    def sh(self, *a, cwd=None, ok=True):
        r = subprocess.run(a, cwd=cwd or self.clone, capture_output=True, text=True)
        if ok:
            self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        return r

    def put(self, name, text, where=None):
        with open(os.path.join(where or self.clone, name), "w", encoding="utf-8") as f:
            f.write(text)

    def tool(self, *a, ok=True):
        return self.sh(sys.executable, "-I", "tools/feed.py", *a, "--data", self.data, ok=ok)

    def publish(self, run, ok=True):
        f = os.path.join(self.tmp, "run.json")
        json.dump(run, open(f, "w"))
        return self.tool("publish", "--type", "daily", "--run", f, ok=ok)

    def remote_file(self, name, ref="main"):
        return self.sh("git", "--git-dir", self.remote, "show", f"{ref}:{name}").stdout

    def post(self, **k):
        p = dict(json.loads(self.remote_file("posts.json"))["posts"][0])
        p.pop("audio", None); p.pop("addedAt", None)
        return {**p, "id": "aln-2026-new", "url": "https://doi.org/10.1/a", "headline": "A new finding", **k}

    def test_a_post_reaches_main_with_everything_built_from_it(self):
        out = self.publish({"posts": [self.post()], "inboxDone": [{"line": "10.1/wanted", "headline": "A new finding"}],
                            "pendingAdd": ["aln-2026-new | PMC9 | embargoed"], "notes": "## Not posted\n- X: small"})
        self.assertIn("pushed to main", out.stdout)
        p = json.loads(self.remote_file("posts.json"))["posts"][0]
        self.assertEqual((p["id"], p["addedAt"], "citation" in p), ("aln-2026-new", feed.today(), False))
        self.assertEqual(json.loads(self.remote_file("latest.json"))["posts"][0]["id"], "aln-2026-new")
        self.assertIn("A new finding", self.remote_file("feed.xml"))
        self.assertIn(f"# posted {feed.today()}: A new finding", self.remote_file("inbox.txt"))
        self.assertIn("aln-2026-new | PMC9 | embargoed", self.remote_file("log/pmc-pending.txt"))
        self.assertIn("X: small", self.remote_file(f"log/{feed.today()}-daily.md"))
        # The next run does not read the same papers again.
        self.assertIn("NOTHING NEW", self.quiet_start().stdout)

    def quiet_start(self):
        self.put("inbox.txt", "# Inbox\n")
        return self.tool("start", "--type", "daily")

    def test_start_lists_new_papers_and_the_inbox(self):
        out = self.tool("start", "--type", "daily").stdout
        self.assertIn("10.1/a | Anesthesiology | Doe | trial", out)
        self.assertIn("10.1/wanted", out)
        self.assertIn("Found. It worked.", self.tool("show", "https://doi.org/10.1/A").stdout)

    def test_the_weekly_run_also_sees_the_titles_left_out(self):
        d = json.load(open(self.data))
        d["items"].append(item(doi="10.1/b", title="Attitudes of residents to checklists", firstSeen=NOW))
        self.put(self.data, json.dumps(d))
        self.assertIn("Anesthesiology: Attitudes of residents", self.tool("start", "--type", "weekly").stdout)
        self.assertNotIn("Attitudes of residents", self.tool("start", "--type", "daily").stdout)

    def test_a_build_without_the_tool_leaves_nothing_uncommitted(self):
        self.put("latest.json", "{}")
        self.sh(sys.executable, "-I", "tools/build_site.py", "--base-url", feed.SITE)
        with open(os.path.join(self.clone, "latest.json")) as f:
            self.assertEqual(f.read(), "{}", "the older task prompts do not commit it, and could not rebase")

    def test_a_bad_post_is_refused_and_changes_nothing(self):
        before = self.sh("git", "rev-parse", "HEAD").stdout
        for bad in ({"posts": [self.post(kind="Blog")]}, {"posts": [self.post(url=self.post_url())]}, {"edits": [{"id": "nope", "set": {}}]},
                    {"edits": [{"id": self.first_id(), "set": {"date": "2020-01-01"}}]}):
            r = self.publish(bad, ok=False)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("Not published", r.stderr)
        self.assertEqual(self.sh("git", "rev-parse", "HEAD").stdout, before)
        self.assertEqual(self.sh("git", "status", "--porcelain").stdout, "")

    def first_id(self):
        return json.loads(self.remote_file("posts.json"))["posts"][0]["id"]

    def post_url(self):
        return json.loads(self.remote_file("posts.json"))["posts"][3]["url"]

    def test_someone_elses_push_is_kept(self):
        other = os.path.join(self.tmp, "other")
        self.sh("git", "clone", "-q", self.remote, other)
        self.setup_git(other)
        self.put("inbox.txt", "# Inbox\n10.1/wanted\n10.1/second\n", other)
        self.sh("git", "commit", "-qam", "owner's edit", cwd=other); self.sh("git", "push", "-q", "origin", "main", cwd=other)
        self.publish({"inboxDone": [{"line": "10.1/wanted", "headline": "H"}]})
        self.assertIn("10.1/second", self.remote_file("inbox.txt"))

    def test_when_main_refuses_it_goes_to_a_branch(self):
        hook = os.path.join(self.remote, "hooks", "update")
        with open(hook, "w") as f:
            f.write('#!/bin/sh\n[ "$1" = refs/heads/main ] && { echo "403 not allowed" >&2; exit 1; }\nexit 0\n')
        os.chmod(hook, 0o755)
        branch = f"claude/feed-{feed.today()}-daily"
        self.assertIn(branch, self.publish({"posts": [self.post()]}).stdout)
        self.assertEqual(json.loads(self.remote_file("posts.json", branch))["posts"][0]["id"], "aln-2026-new")

    def test_local_changes_are_never_thrown_away(self):
        self.put("inbox.txt", "mine\n")
        r = self.publish({}, ok=False)
        self.assertIn("changes of its own", r.stderr)
        self.assertEqual(open(os.path.join(self.clone, "inbox.txt")).read(), "mine\n")


if __name__ == "__main__":
    unittest.main(warnings="ignore")
