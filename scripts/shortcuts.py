#!/usr/bin/env python3
"""Writes signed Siri shortcuts to the given folder. Each one's name is the phrase to say."""
import plistlib, subprocess, sys, tempfile, uuid, pathlib

OUT = pathlib.Path(sys.argv[1]); OUT.mkdir(parents=True, exist_ok=True)
act = lambda kind, **p: {"WFWorkflowActionIdentifier": f"is.workflow.actions.{kind}", "WFWorkflowActionParameters": p}
ref = lambda uid, name: {"OutputUUID": uid, "Type": "ActionOutput", "OutputName": name}
attach = lambda uid, name: {"Value": ref(uid, name), "WFSerializationType": "WFTextTokenAttachment"}
def text(prefix, uid, name):
    return {"Value": {"string": prefix + "\ufffc", "attachmentsByRange": {f"{{{len(prefix)}, 1}}": ref(uid, name)}},
            "WFSerializationType": "WFTextTokenString"}

def open_url(url):
    u = str(uuid.uuid4()).upper()
    return [act("url", UUID=u, WFURLActionURL=url), act("openurl", WFInput=attach(u, "URL"))]

def start():
    ask, enc = (str(uuid.uuid4()).upper() for _ in range(2))
    return [act("ask", UUID=ask, WFAskActionPrompt="What's the task, and for how long?", WFInputType="Text"),
            act("urlencode", UUID=enc, WFEncodeMode="Encode", WFInput=text("", ask, "Provided Input")),
            *open_url(text("onetask://start?task=", enc, "URL Encoded Text"))]

def quiet(on):      # focus mode runs these two itself
    return [act("dnd.set", Enabled=int(on), AssertionType="Turned Off",
                FocusModes={"Identifier": "com.apple.donotdisturb.mode.default", "DisplayString": "Do Not Disturb"})]

for name, actions in {"OneTask Quiet On": quiet(True), "OneTask Quiet Off": quiet(False), "One Task": start(), "I want to work on a task": start(), "Pomo": open_url("onetask://listen"), "Resume Task": open_url("onetask://resume"), "Task Done": open_url("onetask://done"), "Pause Task": open_url("onetask://pause"),
                      "More Time": open_url("onetask://more"), "Task Break": open_url("onetask://break")}.items():
    wf = {"WFWorkflowMinimumClientVersion": 900, "WFWorkflowMinimumClientVersionString": "900", "WFWorkflowClientVersion": "2605.0.5",
          "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 59771},
          "WFWorkflowImportQuestions": [], "WFWorkflowTypes": [], "WFWorkflowInputContentItemClasses": [],
          "WFWorkflowHasShortcutInputVariables": False, "WFWorkflowActions": actions}
    with tempfile.TemporaryDirectory() as d:
        raw = pathlib.Path(d) / f"{name}.shortcut"
        raw.write_bytes(plistlib.dumps(wf, fmt=plistlib.FMT_BINARY))
        subprocess.run(["shortcuts", "sign", "--mode", "people-who-know-me", "--input", raw, "--output", OUT / f"{name}.shortcut"], check=True)
    print("made", OUT / f"{name}.shortcut")
