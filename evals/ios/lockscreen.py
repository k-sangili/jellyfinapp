#!/usr/bin/env python3
"""Reads the simulator's media log (stdin) and fails if something played while iOS had every lock screen button off.

The app can't see this itself: when AVKit switches the buttons off, MPRemoteCommandCenter still says they are on.
"""
import re, sys

on, seen, bad, lines, i = {}, 0, [], sys.stdin.read().split("\n"), 0
while i < len(lines):
    line = lines[i]; i += 1
    pid = re.search(r"com\.kamesh\.lumijelly \((\d+)\)", line)
    if not pid: continue
    if "setting supportedCommands" in line:
        body = []
        while i < len(lines) and not re.match(r"\d{4}-\d\d-\d\d ", lines[i]): body.append(lines[i]); i += 1
        on[pid[1]] = "enabled = 1" in "\n".join(body)
    elif m := re.search(r"setting nowPlayingItem from .* to <item:<[^/]*/([^/>]*)/", line):
        seen += 1
        if not on.get(pid[1], False) and m[1] not in bad: bad.append(m[1])
if bad: print("Lock screen: every button was off while this played:", ", ".join(bad))
elif seen: print(f"Lock screen: iOS had buttons on for all {seen} titles it was given.")
else: print("Lock screen: iOS logged nothing, so its buttons were NOT checked.")
sys.exit(bool(bad) or not seen)
