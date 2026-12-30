# Feed: Trust manifest

What each requirement rests on. The design is proven in Lean. The C++ is tested against it, and speed is measured.

| Req | Requirement | Status | Evidence |
|---|---|---|---|
| R1 | Only posts by followed authors, before the time asked for | Proven for the design | `feed_wanted`, `impl_feed_ok` |
| R2 | The newest first | Proven for the design | `feed_complete`, `impl_feed_ok`; `#guard` examples in `Feed/Spec/Properties.lean` |
| R3 | At most 20, and nothing newer left out | Proven for the design | `feed_length`, `feed_complete` |
| R4 | The same when posts were stored out of order | Proven for the design | `impl_feed_ok` has no condition on the data: the design checks the order and otherwise uses the definition |
| R1 to R4 | The C++ function gives the same feeds | Tested | `mil native`: `feed_once` against `Feed.Spec.feed`, random tables in and out of order, memory checks, planted bugs |
| R1 to R4 | The C++ merges as the design does | Tested | `mil native`: `merge_once` against `FeedImpl.mergePage`, a step of the proven design, and `feed_once` uses `merge.hh` |
| R1 | The C++ lookup of whom a user follows | Tested | `mil native`: `followed_once` against `Feed.Spec.followedBy` |
| R5 | The text of a response | Tested | `mil native`: `render` against `Feed.Spec.render` |
| R5 | Requests, status codes, the order of responses | Tested | `goal/workload.py` compares every response with `Feed.Spec.answers`. `tests/native/server_test.py` sends requests that are not valid, in pieces, and from clients that do not read |
| R6 | Processor time, memory, time to start | Measured | `mil bench`, on the machine named in `goal.json`; history in `IMPROVEMENTS.md` |

## Trusted, not verified
1. **The spec:** that `Feed.Spec.feed` is what a feed should be, and that the workload stands for the real one.
2. **`native/main.cc`:** sockets, reading the data file and splitting requests. Only the workload and `server_test.py` try it.
3. **The Lean kernel, gcc, the C++ library and Linux.**

## What the tests do not show
A wrong answer that needs an input nobody tried, such as a table of millions of posts or one particular user number.
