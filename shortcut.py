"""Generate the optional Scan Drop shortcut resource on the macOS runner."""
import plistlib
import uuid

source = str(uuid.uuid4()).upper()
bundle = "com.droplogapp.droplog"
intent = "AnalyzeDashScreenshotIntent"
workflow = {
    "WFWorkflowName": "Scan Drop",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 946986751, "WFWorkflowIconGlyphNumber": 61440},
    "WFWorkflowTypes": [],
    "WFWorkflowActions": [
        {"WFWorkflowActionIdentifier": "is.workflow.actions.takescreenshot",
         "WFWorkflowActionParameters": {"UUID": source}},
        {"WFWorkflowActionIdentifier": bundle + "." + intent,
         "WFWorkflowActionParameters": {
             "UUID": str(uuid.uuid4()).upper(),
             "AppIntentDescriptor": {"AppIntentIdentifier": intent, "BundleIdentifier": bundle, "Name": "DropLog"},
             "screenshot": {"WFSerializationType": "WFTextTokenAttachment",
                            "Value": {"Type": "ActionOutput", "OutputUUID": source, "OutputName": "Screenshot"}}
         }}
    ]
}
with open("Scan Drop.shortcut", "wb") as file:
    plistlib.dump(workflow, file, fmt=plistlib.FMT_BINARY)
