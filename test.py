"""Run with /usr/bin/python3 -I -B test.py on macOS."""
import json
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
