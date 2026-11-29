#!/usr/bin/env python3
"""Runs the feedback hooks on hook-event JSON and checks the output Claude Code reads.

Claude Code reads `additionalContext` and `permissionDecision` only inside
`hookSpecificOutput`, and accepts allow/deny/ask/defer as decisions.
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest

HOOKS = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "settingfiles", "claude", "hooks"
)


def run_hook(name, event, rules_dir):
    result = subprocess.run(
        [sys.executable, "-I", "-B", os.path.join(HOOKS, name)],
        input=json.dumps(event),
        capture_output=True,
        text=True,
        env={**os.environ, "CLAUDE_FEEDBACK_DIR": rules_dir},
        check=True,
    )
    return json.loads(result.stdout) if result.stdout.strip() else {}


def write_rule(rules_dir, count):
    with open(os.path.join(rules_dir, "no-grep.md"), "w", encoding="utf-8") as handle:
        handle.write(
            "---\n"
            "name: no-grep\n"
            "description: use rg\n"
            "count: {}\n"
            "enforce:\n"
            "  - event: pre_bash\n"
            "    when: '^grep '\n"
            "    message: 'use rg instead of grep'\n"
            "---\n".format(count)
        )


class FeedbackHooksTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.rules_dir = self._tmp.name

    def tearDown(self):
        self._tmp.cleanup()

    def guard(self, count):
        write_rule(self.rules_dir, count)
        event = {
            "hook_event_name": "PreToolUse",
            "session_id": "s",
            "tool_name": "Bash",
            "tool_input": {"command": "grep foo bar"},
        }
        return run_hook("feedback-guard.py", event, self.rules_dir)

    def test_warning_reaches_claude_as_additional_context(self):
        output = self.guard(count=1)
        self.assertIn("use rg instead of grep", output["hookSpecificOutput"]["additionalContext"])
        self.assertNotIn("permissionDecision", output["hookSpecificOutput"])

    def test_count_three_asks_the_user(self):
        output = self.guard(count=3)
        self.assertEqual(output["hookSpecificOutput"]["permissionDecision"], "ask")

    def test_count_five_denies(self):
        output = self.guard(count=5)
        self.assertEqual(output["hookSpecificOutput"]["permissionDecision"], "deny")

    def test_settled_rule_is_injected_into_the_prompt(self):
        write_rule(self.rules_dir, count=3)
        event = {"hook_event_name": "UserPromptSubmit", "session_id": "s", "prompt": "hi"}
        output = run_hook("feedback-inject.py", event, self.rules_dir)
        self.assertIn("no-grep", output["hookSpecificOutput"]["additionalContext"])


if __name__ == "__main__":
    unittest.main()
