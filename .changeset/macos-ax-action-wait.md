---
"@cherrystudio/computer-use": patch
---

Skip the macOS redraw delay for dispatch-only accessibility clicks and secondary actions. When an observation is requested without a screenshot, use window change notifications to read back sooner. Restore the normal action timeout after targeted lookups to avoid reporting completed presses as timeouts.
