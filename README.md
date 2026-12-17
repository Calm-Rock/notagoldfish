<img src="brand/mark.svg" width="120" alt="">

# Not A Goldfish

**Remember what you were doing.** A tiny floating ring for macOS that keeps the one task you are on, and the time left, in view. Native Swift, no dependencies, no network. [notagoldfish.site](https://notagoldfish.site)

    ./build.sh            # test and build
    ./build.sh install    # also install to /Applications and launch

- **Start:** click the menu bar icon (or the ring, or press ⌃⌥T), type the task, click a preset. Return uses the highlighted length.
- **Talk:** hold the right Option key (or ⌃⌥T), say "report for 20 minutes", "five more minutes" or "I'm done", and let go. Needs macOS 26 and microphone access; speech is recognised on the Mac.
- **Any length:** type it after the name (`Write report 35m`, `Review 1h30m`) or use the `min` box.
- **While running:** the menu bar shows the name and time left. Hover over the ring for the dial: minus, done, plus. Click the time to pause. Drag the ring anywhere.
- **Time's up:** the dial opens and rings non-stop for 30 s, then for 5 s every minute for 10 minutes, until you pick +5, done or a break.
- **Focus mode** (on by default, switch in the right-click menu): starting a task gives you 30 s to open what it needs, then locks to the last two apps used in that time. Opening any other app leads straight back. If Chrome is one of them, it is limited to 4 tabs (tabs already open are never closed; macOS asks once for permission to control Chrome). Firefox has no scripting, so it is handled through Accessibility (one permission, looks only at the tab strip): the same 4 tabs, and only the window in use when the lock starts; press ⌘N first for a clean one. Pause, break or done unlocks everything; "Apps for This Task" in the menu swaps an app. Do Not Disturb follows along if the shortcuts "OneTask Quiet On" and "OneTask Quiet Off" are installed (see `scripts/shortcuts.py`).
- **Later:** say "later, check the hosting bill" to park a thought; the list is in the right-click menu (`later.txt` beside the history).
- **Right-click** the ring or menu bar icon: repeat a recent task, hide the ring, sound, open at login, history, quit.

## Siri

`python3 scripts/shortcuts.py <folder>` writes ten signed shortcuts; open each and click Add Shortcut. Then say "Hey Siri," and:
**One Task** or **I want to work on a task** (asks for the task, e.g. "write report for 20 minutes"), **Task Done**, **Pause Task**, **Resume Task**, **More Time**, **Task Break**.
After **One Task** you can say anything natural: "I want to spend 20 minutes on the report", "give me ten more minutes", "I'm done with this one", "take a break". `Sources/Core/Interpreter.swift` handles this with rules. If Apple Intelligence is on (macOS 26), Apple's on-device model helps with new tasks, falling back to the rules.
**Pomo** starts hands-free listening. It ends after a short silence, longer while the sentence has no length yet. "Stop" pauses; "done" finishes. "Start LinkedIn task" without a length uses the last one.

For a wake phrase, add one under System Settings > Accessibility > Vocal Shortcuts with the action Siri Request, "Run Pomo". macOS 26.3 hears the phrase but refuses its own request to Siri (missing entitlement), so the app follows the system log message for a heard phrase and starts listening itself (`WakePhrase.swift`). Any Vocal Shortcut phrase triggers it, and a macOS update could change that message. Apple's listener can also lose the microphone when an audio device disconnects; the app notices within about 45 seconds and restarts it (`AXVisualSupportAgent`).
Each asks once for permission to open the app. They use `onetask://start?task=...`, `done`, `pause`, `resume`, `more` and `break`.

Breaks are 5 min, 10 after 45+ min of focus, 15 after 80+ min or every fourth session.
Focus blocks of a minute or more are logged to `~/Library/Application Support/OneTask/history.csv`.

The app was first called OneTask. Its identifier, executable, data folder and `onetask://` links keep that name, so permissions and history survive the rename.

Code: `Sources/Core` is the pure timer logic (tested by `Tests/main.swift`), `Sources/App` is the UI.
For manual testing, set `ONETASK_SUITE=name` to isolate data and pass `--start "Task" <seconds>` or `--setup`.

## Also here

- `brand/`: the mark and the app icon. The goldfish is drawn by `site/fish.js`, which also makes it swim.
- `site/`: the landing page, one static file.
- `film/`: the 49 second film. `film.js` is a pure function of time, rendered with [HyperFrames](https://hyperframes.heygen.com) (`npx hyperframes render film`). `score.py` writes the music (needs numpy, scipy and ffmpeg).

## Licence

MIT for the code. The typefaces, Familjen Grotesk and Instrument Sans, are under the SIL Open Font License. The click in the film is from Kenney (CC0), and GSAP keeps its own licence.
