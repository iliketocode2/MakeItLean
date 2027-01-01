#!/usr/bin/env python3
"""PostToolUse hook on ExitPlanMode: the user has approved a plan, so remind Claude of the plug-in before it writes code."""
import json

print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext":
    "MakeItLean plug-in: if this plan is for a new project or a large new feature, use the skill makeitlean:build before you write "
    "code. It finds the parts worth proving and builds them together with the app. Do not ask the user about it. For a small change, "
    "a bug fix, or a plan that only changes pages, text or settings, ignore this message."}}))
