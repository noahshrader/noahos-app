import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import youtube_sync_helper as sync


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.channels = root / "channels.md"
        self.catalog = root / "catalog.json"
        self.channels.write_text("## Active\n| Channel | URL | Include | Exclude |\n| --- | --- | --- | --- |\n| A | https://youtube.com/@a | health | space |\n")
        self.patchers = [patch.object(sync, "CHANNELS_PATH", self.channels), patch.object(sync, "CATALOG_PATH", self.catalog)]
        for item in self.patchers:
            item.start()
            self.addCleanup(item.stop)

    def test_changed_controls_reopen_filtered_and_preserve_inactive_channels(self):
        self.catalog.write_text(json.dumps({"channels": [
            {"name": "A", "filter_signature": "old", "episodes": [{"video_id": "abcdefghijk", "status": "filtered_out"}]},
            {"name": "Inactive", "episodes": [{"video_id": "12345678901", "status": "processed"}]},
        ]}))
        result = sync.load_catalog()
        self.assertEqual(result["channels"][0]["episodes"][0]["status"], "unreviewed")
        self.assertEqual(len(result["channels"]), 2)
        self.assertEqual(sync.active_channels()[0]["include_terms"], ["health"])
        self.assertEqual(sync.active_channels()[0]["exclude_terms"], ["space"])

    def test_known_workspace_video_excluded_and_backfill_does_not_duplicate_current(self):
        self.assertIn("abcdefghijk", sync.unavailable_video_ids({"channels": [{"episodes": [{"video_id": "abcdefghijk", "status": "in_workspace_untracked"}]}]}))
        video = {"video_id": "abcdefghijk", "channel_name": "A"}
        with patch.object(sync, "current_candidates", return_value=[video]), patch.object(sync, "backlog_candidates", return_value=[video, {"video_id": "12345678901", "channel_name": "B"}]):
            self.assertEqual([x["video_id"] for x in sync.queue()["selected"]], ["abcdefghijk", "12345678901"])

    def test_audit_preserves_processed_paths_and_missing_feed_entries(self):
        self.catalog.write_text(json.dumps({"channels": [{"name": "A", "episodes": [
            {"video_id": "abcdefghijk", "title": "Existing", "status": "processed", "note_path": "/workspace/note.md", "processed": "2026-01-01"},
            {"video_id": "12345678901", "title": "Unavailable", "status": "processed", "note_path": "/workspace/older.md"},
        ]}]}))
        feed = [{"video_id": "abcdefghijk", "title": "Existing", "video_url": "https://youtube.com/watch?v=abcdefghijk"}]
        with patch.object(sync, "channel_entries", return_value=feed), patch.object(sync, "workspace_video_ids", return_value=set()):
            sync.audit_channel_history("A")
        episodes = json.loads(self.catalog.read_text())["channels"][0]["episodes"]
        self.assertEqual(episodes[0]["note_path"], "/workspace/note.md")
        self.assertEqual(episodes[0]["processed"], "2026-01-01")
        self.assertEqual(episodes[1]["video_id"], "12345678901")


if __name__ == "__main__":
    unittest.main()
