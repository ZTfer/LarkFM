# Behavior Contract native-v1 (E1 slice)

Platform-agnostic golden cases for playback progress. Apple executes these as documentation-backed tests; full automation may use in-memory fakes.

## Cases

| ID | Intent |
|----|--------|
| `e1-pause-persist` | Pause writes position immediately (not only on throttle) |
| `e1-restore-paused` | After reopen, last episode restores to saved position and stays paused |
| `m3-queue-continuous` | Natural end with continuous play on advances to the queued episode and empties the manual queue |
| `m3-sleep-blocks-next` | Sleep set to end of episode blocks advancement; the queued item stays |

See `cases/*/expected.json`.


## macOS Flutter 兼容行为

macOS 手动队列项在该集自然结束时移除。连续播放先取可播放的手动队列项，队列耗尽默认停止。用户开启队列外续播后，按发布日期降序从有效订阅的未听剧集中取下一项。关闭连续播放、没有有效候选和睡眠到期都会停止推进。恢复计时及播放会话后保持暂停。

显式定位或停止时，已知时长不超过 5 分钟且达到 95%，或更长节目剩余不超过 60 秒，视为已听。未知时长只能经自然结束或显式标记判为已听。
