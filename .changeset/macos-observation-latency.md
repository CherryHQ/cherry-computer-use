---
"@cherrystudio/computer-use": patch
---

Reduce macOS window observation and query latency by avoiding redundant permission diagnostics and run loop polling during page input discovery.

Skip hidden submenus when reading macOS windows. Structured AX reads now omit text formatting and reuse successful accessibility initialization within the same app session.
