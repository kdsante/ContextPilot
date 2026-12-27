"""Run with /usr/bin/python3 -I -B test.py on macOS."""
import json
import sqlite3
import subprocess
import tempfile
import unittest
import uuid
from pathlib import Path

BACKEND = Path(__file__).resolve().with_name("assistant.py")
POLICY = '(version 1)(allow default)(deny file-write* (subpath (param "CP_ROOT")))(deny network*)'


class PanelTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.key = str(uuid.uuid4())
        self.scope = "thread:local:" + self.key
        folder = self.home / ".codex/sessions/2000/01/01"
        folder.mkdir(parents=True)
        self.record = folder / ("rollout-2000-01-01T00-00-00-" + self.key + ".jsonl")
        self.record.touch()
        self.sequence = 0
        self.start()
        self.ask("switch", kind="thread", id=self.key)

    def start(self):
        root = self.home / ".codex"
        self.child = subprocess.Popen(
            ["/usr/bin/sandbox-exec", "-D", "CP_ROOT=" + str(root), "-p", POLICY,
             "/usr/bin/python3", "-B", "-E", "-s", str(BACKEND),
             str(self.home / "run"), str(self.home / "support")],
            env={"HOME": str(self.home), "PATH": "/usr/bin:/bin", "TMPDIR": str(self.home)},
            cwd=self.home, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(self.stop, self.child)

    def stop(self, child):
        if child.stdout.closed:
            return
        child.stdin.close()
        self.assertEqual(child.wait(timeout=10), 0)
        child.stdout.close()

    def ask(self, op, **fields):
        print(json.dumps(dict(op=op, **fields)), file=self.child.stdin, flush=True)
        result = json.loads(self.child.stdout.readline())
        self.assertNotIn("failed", result)
        return result

    def tick(self):
        items = self.ask("tick", full=True, picker=True)["items"]
        self.assertEqual(len(items), 1)
        return items[0]

    def event(self, kind, **fields):
        self.sequence += 1
        row = dict(type="event_msg", timestamp="2000-01-01T00:00:%02dZ" % self.sequence,
                   payload=dict(type=kind, **fields))
        with self.record.open("a") as stream:
            print(json.dumps(row), file=stream)

    def usage(self, n):
        self.event("token_count", info=dict(model_context_window=1000,
                                          last_token_usage=dict(total_tokens=n)))

    def test_completion(self):
        self.usage(900)
        self.event("task_complete")
        self.assertFalse(self.tick()["alert"])
        self.event("task_started")
        self.usage(850)
        item = self.tick()
        self.assertEqual((item["used"], item["window"], item["alert"]), (850, 1000, False))
        self.event("task_complete", status="completed")
        self.assertEqual(self.tick()["alertPercent"], 85)
        self.assertFalse(self.tick()["alert"])

    def test_interruption(self):
        self.tick()
        for kind in ("turn_aborted", "context_compacted", "task_failed"):
            self.event("task_started")
            self.usage(990)
            self.event(kind)
            self.event("task_complete")
            self.assertFalse(self.tick()["alert"])

    def test_rule(self):
        self.tick()
        self.ask("rule", scope=self.scope, limit=95, enabled=True)
        self.stop(self.child)
        self.start()
        self.assertEqual(self.tick()["threshold"], 95)
        self.event("task_started")
        self.usage(900)
        self.event("task_complete")
        self.assertFalse(self.tick()["alert"])
        self.ask("rule", scope=self.scope, inherit=True)
        self.assertEqual(self.tick()["threshold"], 85)
        self.ask("enabled", enabled=False)
        self.event("task_started")
        self.usage(990)
        self.event("task_complete")
        self.assertFalse(self.tick()["alert"])

    def test_reordered_chunked_usage(self):
        self.tick()
        self.event("task_started")
        usage = dict(type="token_count", info=dict(
            model_context_window=2000, total_token_usage=dict(total_tokens=9000),
            last_token_usage=dict(total_tokens=1800)))
        event = dict(timestamp="2000-01-01T00:00:02Z", ordinal=42, payload=usage, type="event_msg")
        raw = json.dumps(event, separators=(", ", " : "))
        with self.record.open("a") as stream:
            stream.write(raw[:-2])
        self.assertIsNone(self.tick()["used"])
        with self.record.open("a") as stream:
            stream.write(raw[-2:] + "\n")
        self.assertEqual(self.tick()["used"], 1800)
        self.event("task_complete", status="completed")
        self.assertEqual(self.tick()["alertPercent"], 90)
        self.assertFalse(self.tick()["alert"])

    def test_local_privacy(self):
        name = "Synthetic title " + uuid.uuid4().hex
        secret = "Sample message " + uuid.uuid4().hex
        index = self.home / ".codex/session_index.jsonl"
        index.write_text(json.dumps(dict(id=self.key, thread_name=name,
                                         updated_at="2000-01-01T00:05:00Z")) + "\n")
        self.event("task_started", text=secret)
        self.usage(760)
        before = {file: file.read_bytes() for file in (index, self.record)}
        item = self.tick()
        self.assertEqual((item["name"], item["used"]), (name, 760))
        self.assertNotIn(secret, json.dumps(item))
        self.ask("rule", scope=self.scope, limit=90, enabled=True)
        prefs = self.home / "support/progress.json"
        self.assertEqual(prefs.stat().st_mode & 0o777, 0o600)
        self.assertEqual(prefs.parent.stat().st_mode & 0o777, 0o700)
        self.assertTrue(all(token not in prefs.read_text() for token in (name, secret)))
        self.assertEqual(before, {file: file.read_bytes() for file in before})
        self.stop(self.child)
        self.start()
        self.assertEqual(self.tick()["threshold"], 90)
        self.assertFalse(self.tick()["alert"])

    def test_project_follow_and_override(self):
        project = str(uuid.uuid4())
        scope = "project:local:" + project
        db = sqlite3.connect(self.home / ".codex/state_5.sqlite")
        self.addCleanup(db.close)
        db.executescript("""
            CREATE TABLE projects(id, name, position);
            CREATE TABLE project_roots(project_id, path);
            CREATE TABLE thread_sections(id, name);
            CREATE TABLE thread_spawn_edges(child_thread_id);
            CREATE TABLE threads(id, project_id, cwd, is_pinned, thread_section_id,
                section_position, recency_at_ms, updated_at_ms, created_at_ms,
                archived, attached_thread_parent_id, title);
        """)
        db.execute("INSERT INTO projects VALUES (?, 'Travel', 1)", (project,))

        def add(key):
            db.execute("INSERT INTO threads(id, project_id, title) VALUES (?,?,?)",
                       (key, project, "Maps"))
            db.commit()

        def items():
            return {t["id"]: t for t in self.ask("tick", picker=True, full=True)["items"]}

        add(self.key)
        self.ask("switch", kind="project", id=project)
        self.assertEqual(len(items()), 1)  # Manual and project overlap.
        self.ask("rule", scope=scope, limit=80, enabled=True)
        self.assertEqual(self.tick()["threshold"], 80)
        self.ask("rule", scope=self.scope, limit=90, enabled=True)
        new = str(uuid.uuid4())
        self.record.with_name(self.record.name.replace(self.key, new)).touch()
        add(new)
        self.assertEqual({k: t["threshold"] for k, t in items().items()},
                         {self.key: 90, new: 80})
        self.ask("switch", kind="thread", id=new, off=True)
        self.stop(self.child)
        self.start()
        self.assertEqual(set(items()), {self.key})
        self.ask("rule", scope=self.scope, inherit=True)
        self.assertEqual(self.tick()["threshold"], 80)
        self.ask("rule", scope=scope, inherit=True)
        self.assertEqual(self.tick()["threshold"], 85)

    def test_record_symlink_skipped(self):
        path = self.record.rename(self.home / "unrelated")
        self.record.symlink_to(path)
        self.assertEqual(self.tick()["phase"], "记录不可用")

    def test_language_persistence_and_alert(self):
        original = self.ask("tick", full=True, picker=True)
        self.assertEqual(original["language"], "en")
        self.assertTrue(original["items"][0]["name"].startswith("Chat · "))
        self.ask("rule", scope=self.scope, limit=90, enabled=True)
        self.event("task_started")
        self.usage(920)
        self.assertFalse(self.tick()["alert"])
        self.ask("language", language="zh-Hans")
        self.event("task_complete")
        row = self.tick()
        self.assertEqual((row["id"], row["threshold"], row["alertPercent"]),
                         (self.key, 90, 92))
        self.assertTrue(row["name"].startswith("对话 · "))
        self.ask("language", language="en")
        self.assertFalse(self.tick()["alert"])
        self.ask("language", language="zh-Hans")
        self.stop(self.child)
        self.start()
        result = self.ask("tick", full=True, picker=True)
        self.assertEqual(result["language"], "zh-Hans")
        self.assertEqual(result["items"][0]["threshold"], 90)
        self.assertFalse(result["items"][0]["alert"])
        self.ask("language", language="en")
        self.stop(self.child)
        self.start()
        self.assertEqual(self.ask("tick")["language"], "en")

    def test_language_legacy_preferences(self):
        self.ask("rule", scope=self.scope, limit=83.5, enabled=False)
        self.ask("enabled", enabled=False)
        self.stop(self.child)
        path = self.home / "support/progress.json"
        before = json.loads(path.read_text())
        before.pop("language", None)
        before.update(notes={"old": "Retain this note"}, excluded=[str(uuid.uuid4())],
                      subscriptions=[str(uuid.uuid4())])
        path.write_text(json.dumps(before))
        self.start()
        first = self.ask("tick", picker=True)
        self.assertEqual(first["language"], "en")
        self.assertFalse(first["enabled"])
        self.assertEqual(json.loads(path.read_text()), before)
        self.ask("language", language="zh-Hans")
        after = json.loads(path.read_text())
        self.assertEqual(after.pop("language"), "zh-Hans")
        self.assertEqual(after, before)
        for bad in ("", "zh", None, 42, {"en": True}):
            print(json.dumps(dict(op="language", language=bad)), file=self.child.stdin, flush=True)
            self.assertTrue(json.loads(self.child.stdout.readline())["failed"])
        self.assertEqual(json.loads(path.read_text()), dict(before, language="zh-Hans"))

    def test_language_preserves_user_names(self):
        title = "地图 / Tides"
        (self.home / ".codex/session_index.jsonl").write_text(json.dumps(
            dict(id=self.key, thread_name=title, updated_at="2000-01-01T01:20:00Z")) + "\n")
        for lang in ("en", "zh-Hans", "en"):
            self.ask("language", language=lang)
            r = self.ask("tick", picker=True, full=True)
            self.assertEqual((r["language"], r["items"][0]["name"], r["candidates"][0]["name"]),
                             (lang, title, title))

    def test_projection(self):
        self.tick()
        self.event("task_started")
        self.event("token_count", extra=dict(info=dict(model_context_window=1000,
                                                      last_token_usage=dict(total_tokens=999))))
        self.event("task_complete")
        item = self.tick()
        self.assertIsNone(item["used"])
        self.assertFalse(item["alert"])


if __name__ == "__main__":
    unittest.main()
