---
"@cherrystudio/computer-use": minor
---

List eligible windows in a Windows app session with `listWindows` and observe one with `getAppState({ windowId })`. Default and explicit selection share candidate filtering, so a hidden or degenerate main window no longer masks a usable window. Actions stay bound to the observed window.
