# Improvements tried

Written by `mil improve`. Read it before you try something: an idea marked "dead end" was measured and did not help.
"Small gain" means real, but less than the goal asks for. "Inconclusive" means that the noise hid any difference there may be.

| # | Date | Idea | Verdict | Result | Version |
|---|---|---|---|---|---|
| 1 | 2026-12-28 | The plain server: the rule as written, one response at a time | start | cpu_us_per_request 56.06 | b9c3b1acba21 |
| 2 | 2026-12-28 | An index of each author's posts; merge the newest of the followed ones | kept | cpu_us_per_request 60.25 to 9.753: -83.8% (99% interval -87.2% to -79.5%) | bb00aee678f2 |
| 3 | 2026-12-28 | Do not check that posts are stored in time order | rejected | mil native: FAILED (seed 971589407): feed_once is not Feed.Spec.feed (as it ships): | 78f02c795c2e |
| 4 | 2026-12-28 | Send the responses to all requests that one read brought together, in one system call | kept | cpu_us_per_request 9.163 to 5.837: -36.3% (99% interval -53.6% to -12.6%) | f6370ac9c79f |
| 5 | 2026-12-28 | Sort the follow table by user when the server starts, instead of reading all of it for every request | kept | cpu_us_per_request 5.75 to 3.604: -37.3% (99% interval -53.9% to -14.8%) | 44685f493ea9 |
| 6 | 2026-12-28 | Read requests in place and write responses straight into the output: no temporary strings | inconclusive | cpu_us_per_request 3.48 to 3.067: -11.9% (99% interval -23.5% to +1.5%): the noise is larger than the gain | 5d657d95a357 |
| 7 | 2026-12-29 | The merge step in a header of its own, so that it can be compared with the design. The two versions are equally fast, within the noise | correction | cpu_us_per_request 4.626 | 50bf5a534511 |
