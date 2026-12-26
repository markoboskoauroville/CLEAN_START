# LESSONS: Clean Start (Mantra)

Every mistake met on the way, and what it taught. Newest last.

1. **21.11.2026, the one-title guard copied from MANTRA_ROOM fails every app without TOP.** Its line
   `grep -q TopRow.float && … || FAIL` runs FAIL when the app has no TopRow.float. Our copy checks TOP only when TOP exists.
2. **21.11.2026, the BTM database is readable without a password.** `/private/var/db/com.apple.backgroundtaskmanagement/
   BackgroundItems-v13.btm` is -rw-r--r--, so `sfltool dumpbtm` (needs root) is not needed. It is an NSKeyedArchiver
   archive: decode with your own NSCoding classes mapped by `setClass(_:forClassName:)`; PropertyListSerialization alone
   gives opaque UID objects.
3. **21.11.2026, BTM keeps records of old users** (eleven GeneratedUIDs on this Mac after migrations). Only the current
   user's GeneratedUID and the root record are read, or old items appear twice.
4. **21.11.2026, the Automation check must not ask.** `AEDeterminePermissionToAutomateTarget(…, askUserIfNeeded: false)`
   returns -600 while System Events is not running; start it in the background (`open -g -j`) and check again, never
   send an Apple event to find out (that would raise the dialog).
5. **21.11.2026, dummies outside ~/Library/LaunchAgents.** A new plist there raises macOS's "Background Items Added"
   notification on Marko's screen. Test plists live in a scratch folder given by CLEANSTART_TEST_DIR; the real
   `launchctl disable/enable gui/<uid>/<label>` path is exercised the same way.
6. **21.11.2026, empty plists exist.** Two Google keystone agents are `{}`: say "empty plist", not "could not be read".
7. **21.11.2026, reading must not create.** v1 created the state folder on `--status`; from v2 it is made on the first write.
8. **21.11.2026, off-screen SwiftUI switches draw without the accent colour.** `.tint(Palette.green)` makes ON green in
   the shot and the window alike.
9. **21.11.2026, `sips -c --cropOffset` does not crop from the top as expected** when slicing tall screenshots; PIL crops
   did. Look at the top of a shot before judging it.
10. **21.11.2026 (Fable's score 7/10 for v2), half a press is worse than none.** v2 switched the gui items first and asked
    for the password after: a cancel left Marko half clean. Now the administrator step comes first, a missing permission is
    asked about before anything changes, and every change is read back from launchd before it is counted.
11. **21.11.2026, a test mode must not hide the updater.** v2 skipped the updater in test mode and activated itself in real
    mode, so the update could not be proven without taking focus. From v3 `CLEANSTART_TEST_UPDATE=1` runs it quietly; the
    proof had to go v3 → v4 instead of v2 → v3.
12. **21.11.2026, the main queue is not served while NSAlert.runModal runs.** A `DispatchQueue.main.asyncAfter` print never
    came; a Timer added to `.modalPanel` does. The alert itself is placed by AppKit on the main screen (the BenQ).
13. **21.11.2026, read-only beats locked.** v4 showed LOCKED on system extensions in test mode; a row that has no switch
    shows SETTINGS/SHOWN in every mode.
14. **21.11.2026, inactive windows grey every switch.** The state is said in words beside the switch (ON green, OFF grey),
    which keep their colour.
15. **21.11.2026, zsh does not split a command kept in a variable** (`AX="python3 ax.py"; $AX` fails): use a function.
16. **21.11.2026, a score cannot reach 10 on what only Marko's hand proves.** The real administrator password dialog, real
    System Events changes and a real login after a Clean are his to press and restart; v5 stays at 9 of 10 and says so.
17. **21.11.2026, the master's first plan missed the order of a press.** It did not say the administrator step comes first;
    it was found only at scoring (lesson 10). A plan for anything that changes system state names what happens when the
    user cancels half way.
18. **22.11.2026, a Clean must not kill what authorises his work.** v1-v5 switched iLok/PACE off, so audio plug-ins would stop
    authorising after a Clean. From v6 anything matching the PACE patterns is KEPT on (never disabled, switched on if found off).
    A "turn everything off" tool needs a protected list from the first version; ask which licence helpers his work depends on.
19. **22.11.2026, the test lock must let a dummy carry a protected label.** To prove the keep rule without touching the real PACE
    daemon, dummies in the test folders may have a com.paceap.* label; real items stay locked. `--version` is not a flag: it opens the
    window (use `--status`).
20. **23.11.2026, the mode shown must be read item by item, and a press must leave a trace before it can hang.** Marko: "I put it
    on full start, and it's again a clean start." The CLEAN of 22.11.2026 14:47 was still in force (57 items off), log.txt had no
    NORMAL press after it, and v6's window said "Now: NORMAL START" in green because 6 items had come back on by themselves: the
    mode was "NORMAL unless every item is off". A press that waits for the administrator password wrote nothing before the
    prompt, so a press stuck behind a hidden prompt (or quit) leaves no trace. From v7: CLEAN while anything FULL START would
    bring back is still off; the press and the system labels are logged before the prompt; the window comes to the front first.
21. **23.11.2026, one snapshot is one point of failure.** The "before Clean" state lived only in snapshot.json; once a Clean was
    marked finished (or the file was lost or broken), a second CLEAN would have recorded "off" as the before. From v7 log.txt is a
    ledger: whatever this app switched off last and never back comes back with FULL START, and the newest backup stands in for
    a missing or broken snapshot. Tested with dummies: clean, clean again, full; snapshot forced inactive then CLEAN again;
    snapshot and backups deleted; snapshot made garbage: every dummy came back each time.
22. **15.12.2026, tap latency figures are a recent, decaying window, not "since the tap began".** Read four times 1.5 s apart:
    270 → 173 → 138 → 88 ms while events flowed; with no events they stay frozen. Judge on two reads a few seconds apart, never on one.
23. **15.12.2026, the same delay in two taps is not their fault.** Macro Recorder and G815 Lights showed 1558 / 1565 ms, later 570.3 /
    570.0 ms, in every read, even right after G815 Lights was relaunched: the events arrive late upstream (an input driver such as
    Karabiner's virtual HID or Kensington Konductor, replayed events, WindowServer / coreaudiod load). Relaunching the tapping apps
    "fixed" it only by chance. MAINTENANCE reports a shared delay with its suspects and quits nothing; only a watcher slow on its own
    is relaunched. The morning's 1343 / 1358 ms (1.1 % apart) count as separate.
24. **15.12.2026, a maintenance button is in front when it is pressed.** Judging "the app in front" at that moment judges Clean
    Start. The window keeps the app that was in front before it (activation observer) and checks that one.
25. **15.12.2026, `activate()` from a background app is refused since macOS 14; `open -a` brings the app and its windows forward**
    (that is what fronted Firefox behind the Claude window). The fix reads back the front app afterwards.
26. **15.12.2026, "the app will not come forward" can be a window on another Space.** Firefox's only window was on another desktop of
    the BenQ: absent from CGWindowListCopyWindowInfo(OnScreenOnly), present in OptionAll; `open -a` made Firefox the front app and showed
    nothing. A new window (BiDi browsingContext.create) opened on the current Space. MAINTENANCE compares the two lists for the front app.
27. **15.12.2026 (v10), macOS's tap latency is no evidence against an app.** CGGetEventTapList counts from the events' own time stamps, so
    late, replayed or posted events make a watcher look slow: it said 829 to 3163 ms while a probe at the end of the chain measured
    keys and clicks 1 to 3 ms late (highest 15 ms). An app is judged by its own clock around its own callback (kit tap-guard). MAINTENANCE reports
    the figure and quits nothing because of it. Supersedes the "only a watcher slow on its own is relaunched" of 23.
28. **15.12.2026 (v10), a tap that is off can be healthy.** Apps with kit tap-guard switch a tap off while it has no job. Clean Start v9 would
    relaunch them, so v10 goes in BEFORE the first of them.
29. **26.12.2026 (v12), compare a finder with a list made by hand before believing it.** The first real run named 10 leftovers, the accepted
    table 4. Waves' helper says `com.waves` while its app is `com.WavesAudio.central`; macFUSE has no app, only a file system and a
    preference pane. A doubt about the maker now counts as installed.
30. **26.12.2026 (v12), items inside apps come out of the database as "/Contents/...".** The list had shown that short path since v1 because
    the join was skipped for anything starting with "/". `Leftovers.inside` gives the full path.
31. **26.12.2026 (v12), inline code is not a path.** `bash -c "/x y"` looked like a lost work folder; caught by the test.
