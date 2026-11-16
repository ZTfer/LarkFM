# Behavior Contract native-v1 (E1 slice)

Platform-agnostic golden cases for playback progress. Apple executes these as documentation-backed tests; full automation may use in-memory fakes.

## Cases

| ID | Intent |
|----|--------|
| `e1-pause-persist` | Pause writes position immediately (not only on throttle) |
| `e1-restore-paused` | After reopen, last episode restores to saved position and stays paused |

See `cases/*/expected.json`.
