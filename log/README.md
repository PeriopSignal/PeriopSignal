# Triage logs

One file per run (`YYYY-MM-DD-daily.md` or `YYYY-MM-DD-weekly.md`): what each journal published in the window (via Crossref), what was posted, and the strongest candidates that were not posted, with reasons. Use these to audit misses and tune the quality bar.

`last-run.json` is where `tools/feed.py` notes how far each kind of run has read, so that the next one starts from there. A run that could not publish does not move it, so its papers are listed again.
