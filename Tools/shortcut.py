"""Writes the Swoop shortcut: whatever is shared becomes a small file in iCloud Drive > Shortcuts > Swoop.

A link is saved as a link, also when an app sends a small picture along with it. A text keeps its words, and
every link in it. A picture, a recording, a PDF or any other file is saved as it is, and several of them
together become a folder.

    python3 Tools/shortcut.py Swoop.shortcut           writes it and has Apple sign it, so that it can be opened
    python3 Tools/shortcut.py Swoop.shortcut --test    also gives back what it saw, for “shortcuts run”

Opening the file adds the shortcut, and iCloud brings it to the iPhone and iPad. macOS and iOS ask once for each
kind of thing whether it may be saved. “Replace” only adds a copy, so the old one has to be deleted by hand."""
import os, plistlib, subprocess, sys, tempfile, uuid
new = lambda: str(uuid.uuid4()).upper()
isTest = "--test" in sys.argv
with open("/System/Applications/Shortcuts.app/Contents/Info.plist", "rb") as app: version = plistlib.load(app)["CFBundleVersion"]
kind, links = new(), new()
def output(of, name): return {"Value": {"OutputUUID": of, "OutputName": name, "Type": "ActionOutput"}, "WFSerializationType": "WFTextTokenAttachment"}
def text(*parts):
    """Words and variables, one after the other."""
    words, places = "", {}
    for part in parts:
        if isinstance(part, str): words += part
        else:
            places["{%d, 1}" % len(words)] = part.get("Value", part)
            words += "\ufffc"
    return {"Value": {"string": words, "attachmentsByRange": places}, "WFSerializationType": "WFTextTokenString"}
now = {"Type": "CurrentDate", "Aggrandizements": [{"Type": "WFDateFormatVariableAggrandizement", "WFDateFormatStyle": "Custom", "WFDateFormat": "yyyy-MM-dd HH.mm.ss.SSS", "WFISO8601IncludeTime": False}]}
shared = {"Value": {"Type": "ExtensionInput"}, "WFSerializationType": "WFTextTokenAttachment"}
def act(name, **values): return {"WFWorkflowActionIdentifier": "is.workflow.actions." + name, "WFWorkflowActionParameters": values}
def save(what, extension): return act("documentpicker.save", WFInput=what, WFAskWhereToSave=False, WFSaveFileOverwrite=False, WFFileDestinationPath=text("Swoop/", now, extension), UUID=new())
def tell(body): return act("notification", WFNotificationActionTitle="Swoop", WFNotificationActionBody=body, WFNotificationActionSound=False, UUID=new())
def either(conditions, yes, no):
    """If any of these is true. Since iOS 18 the conditions are a table. The older way with only one is ignored, and then “Otherwise” always runs."""
    group = new()
    rows = [{"WFInput": {"Type": "Variable", "Variable": of}, "WFCondition": code, **({"WFConditionalActionString": word} if word else {})} for of, code, word in conditions]
    table = {"Value": {"WFActionParameterFilterPrefix": 0, "WFActionParameterFilterTemplates": rows}, "WFSerializationType": "WFContentPredicateTableTemplate"}
    return [act("conditional", GroupingIdentifier=group, WFControlFlowMode=0, WFConditions=table, UUID=new()), *yes, act("conditional", GroupingIdentifier=group, WFControlFlowMode=1, UUID=new()), *no, act("conditional", GroupingIdentifier=group, WFControlFlowMode=2, UUID=new())]
CONTAINS, ANY = 99, 100
kinds, found = output(kind, "Type"), output(links, "URLs")
def words():
    """What was said, and the links again below it, since one may stand behind a word where nobody sees it. Without words only the links."""
    both, only = new(), new()
    return either([(kinds, CONTAINS, "Text")],
        [act("gettext", WFTextActionText=text(shared, "\n", found), UUID=both), save(output(both, "Text"), ".txt")],
        [act("gettext", WFTextActionText=text(found), UUID=only), save(output(only, "Text"), ".txt")])
flow = {
    "WFWorkflowClientVersion": version, "WFWorkflowMinimumClientVersion": 900, "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4292093695, "WFWorkflowIconGlyphNumber": 59771},
    "WFWorkflowTypes": ["ActionExtension"],
    # Not Safari's pages, articles and App Store apps: without those here, they come as their address.
    "WFWorkflowInputContentItemClasses": ["WFURLContentItem", "WFStringContentItem", "WFRichTextContentItem", "WFImageContentItem", "WFPDFContentItem", "WFAVAssetContentItem", "WFGenericFileContentItem"],
    "WFWorkflowOutputContentItemClasses": [], "WFWorkflowHasOutputFallback": False, "WFWorkflowHasShortcutInputVariables": True,
    "WFWorkflowNoInputBehavior": {"Name": "WFWorkflowNoInputBehaviorGetClipboard", "Parameters": {}},
    "WFWorkflowImportQuestions": [], "WFQuickActionSurfaces": [],
    "WFWorkflowActions": [
        act("getitemtype", WFInput=shared, UUID=kind),
        # This step only takes text. Anything else stays empty there, without a word about it.
        act("detect.link", WFInput=text(shared), UUID=links),
        *either([(kinds, CONTAINS, "URL")],
            words(),
            either([(kinds, CONTAINS, word) for word in ["Image", "Media", "PDF", "File"]],
                [save(shared, "")],
                either([(found, ANY, None)], words(), [save(shared, "")]))),
        tell("Sent to your Mac"),
        *([act("gettext", WFTextActionText=text("type: ", kinds, " links: ", found), UUID=new())] if isTest else []),
    ],
}
with tempfile.TemporaryDirectory() as folder:
    plain = os.path.join(folder, "Swoop.shortcut")
    with open(plain, "wb") as file: plistlib.dump(flow, file, fmt=plistlib.FMT_BINARY)
    subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", plain, "--output", sys.argv[1]], check=True)
