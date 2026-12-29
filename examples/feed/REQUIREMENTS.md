# Feed: Requirements (v1, DRAFT for approval)

> The worked example for building a fast program from a design in Lean. The data is made up; what matters is the
> path from the plain rule to the fast server.

## 1. What it does
A server answers one question over HTTP: which posts does user U see, written before time T? Posts and the table of who
follows whom are read from a file when it starts, and do not change while it runs.

## 2. Requirements
- **R1. Which posts.** A feed holds posts by authors the user follows, written before the time asked for.
- **R2. Order.** The newest first. Posts written at the same time: the one stored last comes first.
- **R3. Page.** At most 20 posts, and nothing newer is left out.
- **R4. Any data.** R1 to R3 also hold when posts were not stored in the order of their times.
- **R5. Request and response.** `GET /feed?user=U&before=T HTTP/1.1`, both whole numbers below 2^32. The response has
  status 200, a `Content-Length` and the post numbers as in `[31,7]`. Any other request, or one longer than
  64 KB, gets status 400, and the connection ends. Several requests may arrive at once on a connection; responses come
  in the order of the requests. A client that does not read its responses holds up nobody else.
- **R6. Goal** (`goal.json`). As little processor time per request as possible, on the workload in `goal/workload.py`,
  using at most 64 MB of memory and half a second to start.

## 3. Worked examples
Posts 0 to 3 were written by authors 7, 8, 7 and 9 at times 10, 20, 30 and 40.

| Follows | Before | Feed |
|---|---|---|
| 7, 8 | 100 | 2, 1, 0 |
| 7, 8 | 30 | 1, 0 |
| 7, 7 | 100 | 2, 0 |
| nobody | 100 | empty |

## 4. Not included
New posts while the server runs, logins, HTTPS, addresses other than 127.0.0.1.
