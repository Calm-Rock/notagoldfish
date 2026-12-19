<img src="brand/mark.svg" width="120" alt="">

# Not A Goldfish

**Remember what you were doing.** A tiny floating ring for macOS that keeps the one task you are on, and the time left, in view. Native Swift, no dependencies, no network. [notagoldfish.site](https://notagoldfish.site)

    ./build.sh            # test and build
    ./build.sh install    # also install to /Applications and launch

- **Start:** click the menu bar icon (or the ring, or press ⌃⌥T), type the task, click a preset. Return uses the highlighted length.
- **Names that match:** while you type, the best matching past task (used often and lately; the start of its name, or its words) shows in grey. Tab or Right arrow takes it, so the same task keeps the same name and its estimates and "where was I" line up.
- **Rename:** voice misheard the name? Click it on the dial (or Rename Task… in the right-click menu), type, Return; Esc cancels. Or say "rename this to HubSpot research", "call it HubSpot" or "change the name to HubSpot". Only the name changes: the time left, the session, Focus mode's apps and Do Not Disturb stay as they are. Past tasks: Rename a task in Settings, Memory. Every session of that name is renamed, with the history log, Start Again and the task behind a break; a name you already use merges the two, estimates included. Also `onetask://rename?task=...` (needs the token) and the MCP tool `rename_task`.
- **Talk:** hold the right Option key on its own (or hold ⌃⌥T), say "report for 20 minutes", "five more minutes" or "I'm done", and let go. The microphone opens after 0.35 s; a click, a drag or another key while Option is held cancels it, so Option-dragging files never starts listening. Needs macOS 26 and microphone access; speech is recognised on the Mac.
- **Any length:** type it after the name (`Write report 35m`, `Review 1h30m`) or use the `min` box.
- **While running:** the menu bar shows the name and time left. Hover over the ring for the dial: minus, pause (play while paused), done, plus. Clicking the time pauses too. Drag the ring anywhere.
- **Before time runs out:** on focus tasks of 3 minutes or more, a bubble at the ring asks "1 minute left. Need more?", then "30 seconds left. Need more?", with **+10 min** (same task, keeps going) and **I'm good** (also skips the 30 second one), and one soft Tink (none if the alarm sound is None). Ignored, it closes by itself after about 12 seconds. It never covers another question (it waits for that one to close), never takes the keyboard from the app you are typing in, shows even with the ring hidden, and goes when the timer is paused, changed or ends. Adding time arms both again. Off in Settings, General: "Warn before time runs out".
- **Time's up:** the dial opens and rings non-stop for 30 s, then for 5 s every minute for 10 minutes. On a focus task it says what each button does: **+5** and **+10** add minutes to the same task and keep going, the coral check is Done, and "Break, N min" under them finishes and starts a break. A break's own time's up rings the same way. With a task waiting behind it, the coral button is **Back to task** and **+5** gives more break; after a break with no task behind it they are + and Back to work (opens the task box). Nobody answering never drops the waiting task.
- **A break is a pause:** it never throws the task away. Taken with time left (the task running or paused), the dial says what happens: a blue **End break** between minus and plus, and under it "15:00 left on task" (the time the task goes back to). However the break ends (End break, Back to task, End Break or Back to Task in the right-click menu, voice "done", "end the break", "resume" or "back to the task", the `done` and `resume` links, or `finish_task` and `resume` from an assistant), the same task comes back at once with exactly that time, the ring where it was, Focus mode locked to the same apps with no 30 s to settle, and Do Not Disturb back. However long the break was, and also after relaunching: a break that ended long before the launch brings its task back paused. It stays one session: planned unchanged, its focus time before and after the break counted once, one row in `history.csv` with all its minutes, and today's count up by one. The memory calls it "rested" during the break and records how it really ended afterwards. Several breaks in one task work the same way.
- **A break at time's up:** End break (or End Break, or `done`) goes back to idle and asks "Carry on with <task>?" with **10 min** and **I'm done** (no answer in 20 s means done). **Back to task** (under the buttons, or the coral button when the break is over) and `resume` carry it on for 10 minutes at once. Within 2 minutes of the break starting that is the same session: its planned and spent minutes grow and its history row is replaced by one when it really ends. Later it is a new session.
- **Finishing from a break:** the right-click menu during a break with a task waiting has Back to Task, Finish <task> (idle, the session counts as done) and Cancel Timer. Starting a different task during a break leaves the old one as it was recorded (break first).
- **Focus mode** (off unless you turn it on, in the first run window or Settings): starting a task gives you 30 s to open what it needs, then keeps you to the last apps used in that time (2, 3 or 4; 3 unless changed). Opening any other app leads straight back. Apps on the always allowed list are never hidden: Zoom, Microsoft Teams, Slack, FaceTime, Terminal, iTerm2, Ghostty and Warp to start with, so calls and coding agents stay reachable, plus Finder and System Settings. Pause, break or done unlocks everything; going back to the task from a pause or a break locks the same apps again at once. Time's up does not: the lock and Do Not Disturb stay while the dial waits for an answer, so +5 or +10 carries on with no gap, and let go only after 10 minutes with no answer (when the alarm gives up); time added after that brings the same apps back. "Apps for This Task" in the menu swaps an app. Do Not Disturb follows along if the shortcuts "OneTask Quiet On" and "OneTask Quiet Off" are installed (see `scripts/shortcuts.py`).
- **Browser tabs in Focus mode:** a locked task's browser keeps at most 4 tabs (Off, 3, 4, 6 or 8 in Settings). Past the limit it warns ("That's tab 5. Close one?") and closes nothing, or, if you choose, closes the new tab. Tabs already open when the task locks are never closed, and private windows are left alone. Chrome, Microsoft Edge and Brave are followed by tab id; Safari and Arc by count, with the new tab found by where it was added (Safari does not say which of its windows are private). macOS asks once for permission to control each. Firefox has no scripting, so it is handled through Accessibility (looks only at the tab strip), and only the window in use when the lock starts; press ⌘N first for a clean one.
- **Later:** say "later, check the hosting bill" to park a thought; the list is in the right-click menu (`later.txt` beside the history).
- **Right-click** the ring or menu bar icon for actions: start, pause, done, more or less time, a break (and from one, back to the task or finish it), rename the task, Start Again, Where Was I?, the recap, Insights, the Later list, hide the ring, history, Settings and quit.

## First run

The very first launch opens a short window with three steps, Back and Next: name one task (it waits in the task box), choose Focus mode (off by default), and choose Open at login (off by default). The last step explains that the memory features (open files, the last thing you were doing, drift nudges on sites like YouTube) need Accessibility, with a button that opens that pane of System Settings. Nothing is switched on or asked for unless you choose it there, and the app never registers itself as a login item on its own. Existing installs never see this window.

## Settings

**Settings…** in the right-click menu, or ⌘, while one of the app's windows is in front. Every preference lives here:

- **General:** open at login, the alarm sound, the warnings before time runs out, the global shortcut (click it and type a new one; Reset goes back to ⌃⌥T), the evening recap on or off and its hour (6 PM unless changed), and the weekly card on Sundays.
- **Focus:** Focus mode, how many apps it keeps, the always allowed list (add any running app), the browser tab limit and what happens past it.
- **Memory:** a live health check at the top (Accessibility, permission to control each installed browser, drift nudges, whether any session has been recorded), each with a fix button where there is one. Then reopening tabs and files, sharing them with assistants, the never record list, drift nudges and the distraction list, Rename a task, Forget a task and Clear all memory.
- **Voice:** hold right Option to talk, and the experimental "Pomo" wake phrase.

## Memory

The goldfish keeps a small memory of your focus sessions in one file on your Mac
(`~/Library/Application Support/Not A Goldfish/memory.json`) and uses it to:

- **Pick up where you left off.** When a task stops it notes the apps, browser tabs and documents it used.
  Start the task again (or say "where was I?") and it reopens what is closed. Firefox tabs come from
  Firefox's own session file; Chrome and Safari tabs, documents and window titles are read only if
  Automation or Accessibility is already allowed. It never asks for a new permission.
- **Hand back parked thoughts at the break.** "Later, call the bank" waits until the task ends or a break starts.
- **Give honest estimates.** From your finished tasks it learns how long similar ones really take, and says so in
  the task box when your plan is off. Matching is by shared words; Apple's on-device sentence embedding was
  tried and matched the wrong tasks.
- **Nudge when you drift.** Five minutes in an app the task did not use in its first three minutes, or three on
  a site or app from the distraction list (YouTube, Instagram, Reddit and the like to start with), and the ring
  asks if you are still on it. Sites match by the address of the front tab (`youtube.com` also covers
  `m.youtube.com`), apps by their exact name; a task that names the site ("Edit YouTube video") is not drifting.
  Seeing the address needs permission to control the browser (Firefox's comes from its session file). Nothing is blocked.
- **Sum up the day.** At 6 PM, or the hour set in Settings (or from the menu, or "how did today go?"), a card shows
  what was done, what is open, what was parked and where attention went. Pick one thing to start with tomorrow.

All of it can be switched off in Settings, Memory.

## Insights

**Insights…** in the menu (or say "how did this week go?") opens one window worked out from the memory:

1. **Focus by day:** 14 days of bars, this week against last.
2. **Your best hours:** when sessions get finished and when they get stopped, by hour.
3. **Estimates:** planned against real time for each task you have finished three times.
4. **Where attention went:** drift by app or site this week, against last week.
5. **Finish rate:** done, break first, switched and stopped.
6. **Keeps coming back:** tasks worked on across days since they were last finished, with a Start button.
7. **Switching:** new tasks started before the last one ended.
8. **Parked thoughts:** how many later became tasks.
9. **The week:** on Sunday evening the recap card covers the week, with one suggestion (switch it off in Settings, General). **Copy summary** puts it on the clipboard.

The numbers live in `Sources/Core/Insights.swift` and are covered by the tests.

## MCP server

The app ships with an MCP server at `Not A Goldfish.app/Contents/MacOS/goldfish-mcp` (stdio). It reads the memory on this Mac and sends commands through the app's `onetask://` links. Nothing goes over the network.

```sh
claude mcp add notagoldfish -- "/Applications/Not A Goldfish.app/Contents/MacOS/goldfish-mcp"
```

For other clients, use the same path as the `command` of a stdio server. Tools: `get_status`, `start_task`, `pause`, `resume`, `finish_task`, `cancel_task`, `take_break`, `add_time`, `remove_time`, `rename_task`, `park_thought`, `list_parked`, `today_recap`, `weekly_insights`, `where_was_i`, `usual_time`, `history`, `open_insights`, and for coding agents `ask_human`, `check_replies`, `agents_status` (see Working with agents below).

- **Token.** On first launch the app writes a random token (32 hex characters) to the file `token` in its data folder, readable only by you. The server reads it and sends it with every command (`t=<token>`), which is how the app tells an assistant you set up from a link on a web page. See Links below.
- **No silent switching.** `start_task` will not replace a task that is running or paused: it returns an error naming the task and its time left. It replaces only when called with `replace=true`, which an assistant should pass only when you asked to switch.
- **Honest answers.** A command that would change nothing (finishing, pausing, cancelling or changing the time with no timer on, resuming when nothing is paused) comes back as an error with the reason, not as a normal status. `park_thought` is confirmed against `later.txt`.
- **What is shared.** An assistant always gets the timer, task names, minutes, how sessions ended, parked notes, and the names of apps and sites you drifted to. For where a task was left it gets app names and how many tabs and files were open. URLs, page titles, window titles and file paths are given out only if you turn on **Share tabs and files with assistants** in Settings, Memory (off by default; defaults key `shareDetailsWithAssistants`). With it off, `where_was_i` and `history` say that tabs and files are hidden.

The app writes the timer, and that setting, to `state.json` in its data folder so the server can read them. During a break it adds the task waiting behind it (`waitingTask`) and its time left in seconds (`waitingSecondsLeft`, absent when the break came at time's up); `get_status` says both, and `finish_task` or `resume` during a break goes back to that task. For testing, `ONETASK_SUITE` picks a test profile and `GOLDFISH_APP` sends commands to a given copy of the app.

### Links

Any app or web page can open a `onetask://` link, so a link acts on its own only when it carries the token. Without it:

- `start`, `done`, `pause`, `resume`, `more`, `break` and `listen` keep working, because the Siri shortcuts use them, and `recap` and `insights` only open a window.
- Anything that would replace the task on now, cancel it or park a note asks first in the ring's bubble ("Switch to Call the bank?" with Switch and Keep). No answer in 20 seconds means no.
- Everything else is ignored.

## Working with agents

Your agents respect your focus, and you remember what they are doing. The goldfish never blocks or hides an agent's own terminal prompts; it only decides when to ping you, and it remembers.

An agent counts as **with you** for the focus block on now when you typed to it during the block or in the 10 minutes before it started, when its folder name shares a word with the task name, or when you marked it **With me** (for the rest of that task). Agents never get a timer of their own.

**Ping rules, while a focus block runs** (running or paused):

- An agent with you starts waiting (a permission prompt, or idle at its input): the ring's bubble says "<name> is waiting on you." at once. Click it to bring that agent's terminal app forward.
- Any other agent starts waiting: no bubble. A small orange dot on the ring counts the background agents waiting, and they wait for the break. After 10 minutes of waiting, one gentle bubble: "<name> has been waiting 10 min." Once per wait.
- An agent finishing its turn never pings during focus. It goes to the break list.
- No focus block running (nothing on, a break, or time's up): every agent that starts waiting gets the bubble at once.
- Hovering the dial shows the waiting agents in one short line under the time. The menu has an **Agents** list too.
- Focus mode never hides the app an agent runs in (as its hooks report it), whatever the always allowed list says.

**While you focused.** At the break, or when the task ends, a card lists the agents that waited (and how long) or finished turns, each with **Go to it** (brings its terminal app forward) and **With me** (its pings come through for the rest of this task), the open `ask_human` questions with **Approve** and **Dismiss**, and the thoughts you parked. It never shows during focus. **While You Focused…** in the menu brings it back. The evening recap and the weekly insights add a line such as "Agents: notagoldfish finished 6 turns, waited on you 14 min in all." when agents were busy.

**Setting up the hooks.** The check-ins come from Claude Code's hooks, so they do not depend on the model remembering to call a tool. Run

```sh
"/Applications/Not A Goldfish.app/Contents/MacOS/goldfish-mcp" hooks-snippet
```

and paste what it prints into `~/.claude/settings.json` (merge it into `"hooks"` if you already have some; the app never edits that file). It adds `goldfish-mcp hook` to SessionStart, UserPromptSubmit, Notification, Stop and SessionEnd. The hook reads Claude Code's event from stdin, appends one line to `agents.jsonl`, and tells a running app to look (`onetask://agent` with the token, opened in the background). It never prints, always exits 0, makes no network calls and does not open the app if it is closed: the app reads the file when it starts. `goldfish-mcp` with no subcommand is still the MCP server.

**MCP tools for agents.**

- `ask_human(question, urgency)`: `urgency` is `at_break` (the default) or `now`. The question is recorded for the agent in the server's folder. During focus, `now` from an agent that is with you shows the bubble with Approve and Dismiss; everything else waits for the break card. Outside focus it shows at once. It answers in plain text with which happened and when the break is due.
- `check_replies()`: this folder's questions, each approved, dismissed or waiting.
- `agents_status()`: what each agent is doing (working, waiting on you and for what, finished its turn), which are with you, and the questions still open.

**What is stored.** In the data folder, `agents.jsonl`: one line per event with the time, Claude Code's session id, the folder path and name, the event, the app the terminal runs in, and for a Notification the agent's own notification text (such as "Claude needs your permission to use Bash"). It keeps the last 2,000 lines once it passes 3,000. `questions.jsonl`: each `ask_human` question with its folder, urgency and answer. No code, no prompts, no transcripts. **Clear All Memory…** removes both. Assistants connected through the MCP server can read them through `agents_status` and `check_replies`.

## Privacy

- **What it reads.** The app in front, all the time a task runs. With Accessibility allowed: window titles and the document open in a window. Tab titles and URLs from Chrome, Safari, Edge and Brave (with Automation allowed) and from Firefox (its own session file). It reads these when a task stops or pauses, to reopen them later, and during a task it checks the front tab's address against the distraction list. It does not read pages, keystrokes or the screen.
- **Where it lives.** In `~/Library/Application Support/Not A Goldfish`, as plain files on this Mac: `memory.json` (sessions and where they were left), one rolling backup `memory.bak.json`, `later.txt`, `history.csv`, `state.json`, `token`, and with agents `agents.jsonl` and `questions.jsonl` (see Working with agents). If `memory.json` ever cannot be read it is copied to `memory-unreadable-<date>.json` before anything is written, and the backup is used.
- **What leaves the Mac.** Nothing. The app makes no network connections. The one way out is an assistant you connect through the MCP server, which sees what is listed under "What is shared" above.
- **Never recorded.** Chrome incognito windows and Firefox private windows (Safari does not say which of its windows are private, so list the sites instead). Anything on the **Never record** list in Settings, Memory: sites such as `bank.com` (subdomains included) and apps by name. What you say is not written anywhere (set the defaults key `debugVoiceLog` to keep the last 50 sentences in `heard.txt` for tracing misreads).
- **Forgetting.** **Forget a task** in Settings, Memory removes every session of one task, with where it was left and its estimates, from the memory, the backup, Start Again and the history log. **Clear All Memory…** next to it removes all sessions, the Later list, the history log and the backups. Both ask first, and neither can be undone.

## Siri

`python3 scripts/shortcuts.py <folder>` writes ten signed shortcuts; open each and click Add Shortcut. Then say "Hey Siri," and:
**One Task** or **I want to work on a task** (asks for the task, e.g. "write report for 20 minutes"), **Task Done**, **Pause Task**, **Resume Task**, **More Time**, **Task Break**.
After **One Task** you can say anything natural: "I want to spend 20 minutes on the report", "give me ten more minutes", "I'm done with this one", "take a break". `Sources/Core/Interpreter.swift` handles this with rules. If Apple Intelligence is on (macOS 26), Apple's on-device model helps with new tasks, falling back to the rules.
**Pomo** starts hands-free listening. It ends after a short silence, longer while the sentence has no length yet. "Stop" pauses; "done" finishes. "Start LinkedIn task" without a length uses the last one.

For a wake phrase (experimental: turn on **"Pomo" wake phrase** in Settings, Voice; off for new installs, and while it is off the app does not read the system log at all), add one under System Settings > Accessibility > Vocal Shortcuts with the action Siri Request, "Run Pomo". macOS 26.3 hears the phrase but refuses its own request to Siri (missing entitlement), so the app follows the system log message for a heard phrase and starts listening itself (`WakePhrase.swift`). Any Vocal Shortcut phrase triggers it, and a macOS update could change that message. Apple's listener can also lose the microphone when an audio device disconnects; the app notices within about 45 seconds and restarts it (`AXVisualSupportAgent`).
Each asks once for permission to open the app. They use `onetask://start?task=...`, `done`, `pause`, `resume`, `more` and `break`.

Breaks are 5 min, 10 after 45+ min of focus, 15 after 80+ min or every fourth session.
Focus blocks of a minute or more are logged to `~/Library/Application Support/Not A Goldfish/history.csv`.

The app was first called OneTask. Its identifier, executable, settings domain and `onetask://` links keep that name, so permissions and shortcuts survive the rename. The data folder moved from `~/Library/Application Support/OneTask` to `~/Library/Application Support/Not A Goldfish`: the app moves it across at its first launch after the update (if both exist, the new one is used and the old one is left alone), and the MCP server reads the old one until then. `GOLDFISH_DATA` points both at another folder; `ONETASK_SUITE` test profiles keep their own folder.

Code: `Sources/Core` is the pure timer logic (tested by `Tests/main.swift`), `Sources/App` is the UI.
For manual testing, set `ONETASK_SUITE=name` to isolate data and pass `--start "Task" <seconds>`, `--setup`, `--settings` or `--welcome`.

## Also here

- `brand/`: the mark and the app icon. The goldfish is drawn by `site/fish.js`, which also makes it swim.
- `site/`: the landing page, one static file.
- `film/`: the 49 second film. `film.js` is a pure function of time, rendered with [HyperFrames](https://hyperframes.heygen.com) (`npx hyperframes render film`). `score.py` writes the music (needs numpy, scipy and ffmpeg).

## Licence

MIT for the code. The typefaces, Familjen Grotesk and Instrument Sans, are under the SIL Open Font License. The click in the film is from Kenney (CC0), and GSAP keeps its own licence.
