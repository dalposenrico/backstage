import datetime as dt
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sync_snapshot as ss


class SyncSnapshotTests(unittest.TestCase):
    def test_build_snapshot_sanitizes_paths_and_merges_stores(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            data_dir = Path(tmp)
            root = "/Users/enrico/Music/Ableton"
            project_dir = f"{root}/2026/Solar Drift"

            # 2026-12-01T12:00:00Z in Apple reference time (seconds since 2001-01-01)
            apple_ts = int(
                dt.datetime(2026, 12, 1, 12, 0, 0, tzinfo=dt.timezone.utc).timestamp()
                - ss.APPLE_EPOCH_OFFSET
            )

            library = {
                "version": 1,
                "rootPath": root,
                "updatedAt": apple_ts,
                "folderTree": [
                    {
                        "url": f"file://{root}/2026",
                        "name": "2026",
                        "children": [
                            {
                                "url": f"file://{project_dir}",
                                "name": "Solar Drift",
                                "children": [],
                                "project": {
                                    "name": "Solar Drift",
                                    "folderURL": f"file://{project_dir}",
                                    "bpm": 124,
                                    "key": "F♯ minor",
                                    "tags": ["Ambient"],
                                    "plugins": ["ValhallaVintageVerb"],
                                    "latestModification": apple_ts,
                                    "tracks": [
                                        {
                                            "url": f"file://{project_dir}/Exports/Solar%20Drift%20v3.wav",
                                            "relativeFolder": "Exports",
                                            "modificationDate": apple_ts,
                                        }
                                    ],
                                    "versions": [
                                        {
                                            "url": f"file://{project_dir}/Solar%20Drift%20v3.als",
                                            "modificationDate": apple_ts,
                                        }
                                    ],
                                },
                            }
                        ],
                    }
                ],
            }

            (data_dir / "library-snapshot.json").write_text(json.dumps(library))
            (data_dir / "favorites.json").write_text(json.dumps([project_dir]))
            (data_dir / "project-notes.json").write_text(
                json.dumps({project_dir: "Needs wider synth pad"})
            )
            (data_dir / "project-todos.json").write_text(
                json.dumps(
                    {
                        project_dir: [
                            {
                                "id": "11111111-1111-1111-1111-111111111111",
                                "title": "Print stems",
                                "isCompleted": False,
                                "createdAt": apple_ts,
                            }
                        ]
                    }
                )
            )
            (data_dir / "project-progress.json").write_text(
                json.dumps(
                    {
                        project_dir: {
                            "stage": 4,
                            "nextMove": "Check sub bass in mono",
                            "sparkRating": 5,
                        }
                    }
                )
            )
            (data_dir / "project-metadata.json").write_text(
                json.dumps(
                    {
                        project_dir: {
                            "rating": "A",
                            "priority": 1,
                            "dropboxFolderPath": "/Private/Dropbox/Secret",
                        }
                    }
                )
            )
            (data_dir / "daily-focus.json").write_text(
                json.dumps(
                    [
                        {
                            "id": "22222222-2222-2222-2222-222222222222",
                            "title": "Finish mix",
                            "projectPath": project_dir,
                            "createdAt": apple_ts,
                            "completedAt": None,
                        }
                    ]
                )
            )

            fixed_now = dt.datetime(2026, 12, 1, 17, 30, 0, tzinfo=dt.timezone.utc)
            snap = ss.build_snapshot(data_dir, now=fixed_now)

            self.assertEqual(snap["syncedAt"], "2026-12-01T17:30:00Z")
            self.assertEqual(snap["libraryUpdatedAt"], "2026-12-01T12:00:00Z")
            self.assertEqual(len(snap["projects"]), 1)

            proj = snap["projects"][0]
            self.assertEqual(proj["relativePath"], "2026/Solar Drift")
            self.assertTrue(proj["isFavourite"])
            self.assertEqual(proj["stage"], "Mix")
            self.assertEqual(proj["priority"], "P1")
            self.assertEqual(proj["notes"], "Needs wider synth pad")
            self.assertEqual(proj["exports"][0]["name"], "Solar Drift v3.wav")
            self.assertEqual(proj["versions"][0]["name"], "Solar Drift v3.als")

            # Ensure local home directory paths are never leaked in the synced JSON.
            serialized = json.dumps(snap)
            self.assertNotIn("/Users/enrico", serialized)
            self.assertNotIn("/Private/Dropbox", serialized)

            self.assertEqual(len(snap["dailyFocus"]), 1)
            self.assertEqual(snap["dailyFocus"][0]["projectName"], "Solar Drift")
            self.assertFalse(snap["dailyFocus"][0]["isCompleted"])


if __name__ == "__main__":
    unittest.main()
