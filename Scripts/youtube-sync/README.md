# YouTube sync helper

This helper manages channel discovery, transcript retrieval, and the YouTube catalog used by the scheduled NoahOS workflow. The workflow and channel controls live in the workspace under `Areas/NoahOS`.

Set up locally from this directory:

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python youtube_sync_helper.py queue
```

The environment is local and ignored by Git. The default workspace is `~/Library/Mobile Documents/com~apple~CloudDocs/NoahOS`; set `NOAHOS_WORKSPACE` to use another workspace. Transcript cache files are stored outside the repository in `~/Library/Caches/NoahOS/youtube-sync`; `NOAHOS_YOUTUBE_CACHE` overrides that location. The catalog and generated inventory stay in the workspace. Do not commit transcripts, notes, or the virtual environment.

Run `python3 -m unittest discover -s Scripts/youtube-sync -p 'test_*.py'` from the repository root to check the queue and catalog behavior without network access.
