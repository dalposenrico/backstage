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
                                    "creationDate": apple_ts - 86400,
                                    "latestModification": apple_ts,
                                    "activity": {
                                        "backupCount": 14,
                                        "sessionCount": 5,
                                        "estimatedWorkTime": 10800,
                                        "firstSave": apple_ts - 86400,
                                        "latestSave": apple_ts,
                                    },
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
                            "stageChangedAt": apple_ts,
                            "completionPercent": 78,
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
            log_local_ts = (fixed_now - dt.timedelta(minutes=10)).astimezone().strftime("%Y-%m-%dT%H:%M:%S.%f")
            prefs_dir = data_dir / "AbletonPrefs"
            live_12_dir = prefs_dir / "Live 12.1"
            live_12_dir.mkdir(parents=True)
            (live_12_dir / "Log.txt").write_text(
                f'{log_local_ts}: info: Loading document "{project_dir}/Solar Drift v3.als"\n',
                encoding="utf-8",
            )

            snap = ss.build_snapshot(
                data_dir,
                now=fixed_now,
                detect_session=True,
                ableton_prefs_dir=prefs_dir,
                running_ableton_override=("Ableton Live 12 Suite", fixed_now - dt.timedelta(minutes=30)),
            )

            self.assertEqual(snap["syncedAt"], "2026-12-01T17:30:00Z")
            self.assertEqual(snap["libraryUpdatedAt"], "2026-12-01T12:00:00Z")
            self.assertEqual(len(snap["projects"]), 1)

            cur = snap["currentlyWorkingOn"]
            self.assertTrue(cur["abletonRunning"])
            self.assertEqual(cur["abletonApp"], "Ableton Live 12 Suite")
            self.assertEqual(cur["projectName"], "Solar Drift")
            self.assertEqual(cur["relativePath"], "2026/Solar Drift")
            self.assertEqual(cur["activeDocument"], "Solar Drift v3.als")

            proj = snap["projects"][0]
            self.assertEqual(proj["relativePath"], "2026/Solar Drift")
            self.assertTrue(proj["isFavourite"])
            self.assertEqual(proj["stage"], "Mix")
            self.assertEqual(proj["stageChangedAt"], "2026-12-01T12:00:00Z")
            self.assertEqual(proj["completionPercent"], 78)
            self.assertEqual(proj["creationDate"], "2026-11-30T12:00:00Z")
            self.assertEqual(proj["activity"]["backupCount"], 14)
            self.assertEqual(proj["activity"]["sessionCount"], 5)
            self.assertEqual(proj["activity"]["estimatedWorkTimeSeconds"], 10800)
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

    def test_apply_mutations_to_disk_updates_all_stores_and_survives_rebuild(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            data_dir = Path(tmp)
            root = "/Users/enrico/Music/Ableton"
            project_dir = f"{root}/2026/Solar Drift"

            library = {
                "version": 1,
                "rootPath": root,
                "updatedAt": 0,
                "folderTree": [
                    {
                        "url": f"file://{project_dir}",
                        "name": "Solar Drift",
                        "children": [],
                        "project": {
                            "name": "Solar Drift",
                            "folderURL": f"file://{project_dir}",
                            "tracks": [],
                            "versions": [],
                        },
                    }
                ],
            }
            (data_dir / "library-snapshot.json").write_text(json.dumps(library))

            mutations = [
                {
                    "id": "m1",
                    "timestamp": "2026-12-01T18:20:00Z",
                    "tool": "update_project",
                    "projectName": "Solar Drift",
                    "relativePath": "2026/Solar Drift",
                    "fields": {
                        "stage": "Master",
                        "completionPercent": 92,
                        "nextMove": "Check loudness",
                        "notes": "Mastered at -14 LUFS",
                        "isFavourite": True,
                        "rating": "S",
                        "priority": "P1",
                        "clientName": "Acme",
                        "projectKind": "Client",
                        "targetDeadline": "2026-12-20T12:00:00Z",
                        "musicalKey": "A minor",
                    },
                },
                {
                    "id": "m2",
                    "timestamp": "2026-12-01T18:21:00Z",
                    "tool": "add_todo",
                    "projectName": "Solar Drift",
                    "relativePath": "2026/Solar Drift",
                    "title": "Send WAV to client",
                },
                {
                    "id": "m3",
                    "timestamp": "2026-12-01T18:22:00Z",
                    "tool": "complete_todo",
                    "projectName": "Solar Drift",
                    "relativePath": "2026/Solar Drift",
                    "title": "Send WAV to client",
                    "completed": True,
                },
                {
                    "id": "m4",
                    "timestamp": "2026-12-01T18:23:00Z",
                    "tool": "add_daily_focus",
                    "title": "Approve Solar Drift master",
                    "projectName": "Solar Drift",
                    "relativePath": "2026/Solar Drift",
                },
                {
                    "id": "m5",
                    "timestamp": "2026-12-01T18:24:00Z",
                    "tool": "complete_daily_focus",
                    "title": "Approve Solar Drift master",
                    "completed": True,
                },
            ]

            applied = ss.apply_mutations_to_disk(data_dir, mutations)
            self.assertEqual(applied, ["m1", "m2", "m3", "m4", "m5"])

            rebuilt = ss.build_snapshot(data_dir, detect_session=False)
            proj = rebuilt["projects"][0]
            self.assertEqual(proj["stage"], "Master")
            self.assertEqual(proj["completionPercent"], 92)
            self.assertEqual(proj["nextMove"], "Check loudness")
            self.assertEqual(proj["notes"], "Mastered at -14 LUFS")
            self.assertTrue(proj["isFavourite"])
            self.assertEqual(proj["rating"], "S")
            self.assertEqual(proj["priority"], "P1")
            self.assertEqual(proj["clientName"], "Acme")
            self.assertEqual(proj["projectKind"], "Client")
            self.assertEqual(proj["targetDeadline"], "2026-12-20T12:00:00Z")
            self.assertEqual(proj["musicalKey"], "A minor")
            self.assertEqual(len(proj["todos"]), 1)
            self.assertTrue(proj["todos"][0]["isCompleted"])

            focus = rebuilt["dailyFocus"]
            self.assertEqual(len(focus), 1)
            self.assertEqual(focus[0]["projectName"], "Solar Drift")
            self.assertTrue(focus[0]["isCompleted"])

            # Verify clearing completionPercent via None removes it cleanly
            clear_mut = [
                {
                    "id": "m6",
                    "timestamp": "2026-12-01T18:25:00Z",
                    "tool": "update_project",
                    "projectName": "Solar Drift",
                    "relativePath": "2026/Solar Drift",
                    "fields": {"completionPercent": None},
                }
            ]
            self.assertEqual(ss.apply_mutations_to_disk(data_dir, clear_mut), ["m6"])
            cleared = ss.build_snapshot(data_dir, detect_session=False)
            self.assertIsNone(cleared["projects"][0]["completionPercent"])


if __name__ == "__main__":
    unittest.main()
